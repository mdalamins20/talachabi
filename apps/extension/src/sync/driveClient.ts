import type { VaultEnvelope } from '../vault/types';

export class DriveSyncError extends Error {
  constructor(
    public readonly code:
      | 'auth_required'
      | 'offline'
      | 'conflict'
      | 'remote_corrupted'
      | 'server_error',
    message: string,
  ) {
    super(message);
    this.name = 'DriveSyncError';
  }
}

export interface RemoteVaultSnapshot {
  fileId: string;
  etag: string;
  envelope: VaultEnvelope;
}

export interface DriveVaultClient {
  downloadVault(): Promise<RemoteVaultSnapshot | null>;
  uploadVault(params: {
    envelope: VaultEnvelope;
    knownFileId?: string;
    expectedEtag?: string;
  }): Promise<{ fileId: string; etag: string }>;
}

const FILES_BASE = 'https://www.googleapis.com/drive/v3/files';
const UPLOAD_BASE = 'https://www.googleapis.com/upload/drive/v3/files';
const VAULT_FILE_NAME = 'talachabi-vault.json';

export class GoogleDriveAppDataClient implements DriveVaultClient {
  constructor(
    private readonly getAccessToken: () => Promise<string | null>,
    // DECISION: Always wrap `globalThis.fetch` in an arrow function; storing bare
    // `fetch` on a class field and invoking `this.fetchFn(...)` throws
    // `TypeError: Illegal invocation` inside Chrome MV3 Service Workers.
    private readonly fetchFn: typeof fetch = (input, init) =>
      globalThis.fetch(input, init),
  ) {}

  private async authHeaders(extra?: Record<string, string>): Promise<HeadersInit> {
    const token = await this.getAccessToken();
    if (!token) {
      throw new DriveSyncError('auth_required', 'Missing Drive OAuth token.');
    }
    return {
      Authorization: `Bearer ${token}`,
      ...extra,
    };
  }

  private async safeFetch(url: string, init: RequestInit): Promise<Response> {
    try {
      return await this.fetchFn(url, init);
    } catch {
      throw new DriveSyncError('offline', 'Network unavailable.');
    }
  }

  private assertOk(res: Response): void {
    if (res.ok) return;
    if (res.status === 401 || res.status === 403) {
      throw new DriveSyncError('auth_required', 'Drive authorization expired.');
    }
    if (res.status === 412) {
      throw new DriveSyncError('conflict', 'Remote vault changed concurrently.');
    }
    throw new DriveSyncError('server_error', `Drive HTTP ${res.status}`);
  }

  private async findFile(): Promise<{ id: string; headRevisionId?: string } | null> {
    const params = new URLSearchParams({
      spaces: 'appDataFolder',
      q: `name='${VAULT_FILE_NAME}' and trashed=false`,
      fields: 'files(id,name,headRevisionId,modifiedTime,size)',
      orderBy: 'modifiedTime desc',
      pageSize: '20',
    });
    const res = await this.safeFetch(`${FILES_BASE}?${params.toString()}`, {
      method: 'GET',
      headers: await this.authHeaders(),
    });
    this.assertOk(res);
    const data = (await res.json()) as {
      files?: Array<{ id: string; headRevisionId?: string; size?: string | number }>;
    };
    const files = data.files ?? [];
    if (files.length === 0) return null;

    // Prefer the largest vault file if duplicate `talachabi-vault.json` files exist.
    let chosen = files[0];
    let bestSize = Number(chosen.size ?? 0) || 0;
    for (let i = 1; i < files.length; i++) {
      const sz = Number(files[i].size ?? 0) || 0;
      if (sz > bestSize) {
        chosen = files[i];
        bestSize = sz;
      }
    }
    return { id: chosen.id, headRevisionId: chosen.headRevisionId };
  }

  async downloadVault(): Promise<RemoteVaultSnapshot | null> {
    const found = await this.findFile();
    if (!found) return null;

    const res = await this.safeFetch(
      `${FILES_BASE}/${encodeURIComponent(found.id)}?alt=media`,
      {
        method: 'GET',
        headers: await this.authHeaders(),
      },
    );
    if (res.status === 404) return null;
    this.assertOk(res);

    let envelope: VaultEnvelope;
    try {
      const parsed = (await res.json()) as VaultEnvelope;
      if (parsed.v !== 1 || !parsed.kdf || !Array.isArray(parsed.items)) {
        throw new Error('bad envelope');
      }
      envelope = parsed;
    } catch {
      throw new DriveSyncError('remote_corrupted', 'Malformed remote vault JSON.');
    }

    const etag = res.headers.get('etag') ?? found.headRevisionId ?? '';
    return { fileId: found.id, etag, envelope };
  }

  async uploadVault(params: {
    envelope: VaultEnvelope;
    knownFileId?: string;
    expectedEtag?: string;
  }): Promise<{ fileId: string; etag: string }> {
    const payload = JSON.stringify(params.envelope);
    const targetId = params.knownFileId ?? (await this.findFile())?.id;

    if (!targetId) {
      const boundary = 'talachabi_ext_multipart_v1';
      const meta = JSON.stringify({
        name: VAULT_FILE_NAME,
        parents: ['appDataFolder'],
        mimeType: 'application/json',
      });
      const body =
        `--${boundary}\r\n` +
        `Content-Type: application/json; charset=UTF-8\r\n\r\n` +
        `${meta}\r\n` +
        `--${boundary}\r\n` +
        `Content-Type: application/json; charset=UTF-8\r\n\r\n` +
        `${payload}\r\n` +
        `--${boundary}--`;

      const res = await this.safeFetch(
        `${UPLOAD_BASE}?uploadType=multipart&fields=id,headRevisionId`,
        {
          method: 'POST',
          headers: await this.authHeaders({
            'Content-Type': `multipart/related; boundary=${boundary}`,
          }),
          body,
        },
      );
      this.assertOk(res);
      const data = (await res.json()) as { id: string; headRevisionId?: string };
      return {
        fileId: data.id,
        etag: res.headers.get('etag') ?? data.headRevisionId ?? '',
      };
    }

    const extra: Record<string, string> = {
      'Content-Type': 'application/json; charset=UTF-8',
    };
    if (
      params.expectedEtag &&
      (params.expectedEtag.startsWith('"') || params.expectedEtag.startsWith('W/"'))
    ) {
      extra['If-Match'] = params.expectedEtag;
    }
    const res = await this.safeFetch(
      `${UPLOAD_BASE}/${encodeURIComponent(targetId)}?uploadType=media&fields=id,headRevisionId`,
      {
        method: 'PATCH',
        headers: await this.authHeaders(extra),
        body: payload,
      },
    );
    this.assertOk(res);
    const data = (await res.json()) as { id?: string; headRevisionId?: string };
    return {
      fileId: data.id ?? targetId,
      etag: res.headers.get('etag') ?? data.headRevisionId ?? '',
    };
  }
}
