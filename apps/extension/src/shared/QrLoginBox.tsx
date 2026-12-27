import { useCallback, useEffect, useRef, useState } from 'react';
import QRCode from 'qrcode';
import { getSodium, toBase64 } from '../crypto/coreCrypto';
import {
  createQrPairingSession,
  disposeQrPairingSession,
  pollQrPairingOnce,
  type QrPairingSession,
} from '../sync/qrPairing';
import type { PopupStateSnapshot, RuntimeResponse } from './messages';
import type { VaultEnvelope } from '../vault/types';

interface QrLoginBoxProps {
  deviceLabel: string;
  locale: 'en' | 'bn';
  qrSize?: number;
  /**
   * When true (Chrome Extension popup), the ephemeral X25519 keypair is stored
   * inside the Service Worker's RAM-only `chrome.storage.session` so closing
   * the popup while scanning/copying NEVER destroys the active QR session!
   */
  useExtensionServiceWorker?: boolean;
  onExtensionPaired?: (snapshot: PopupStateSnapshot) => void;
  onPaired?: (result: {
    deviceId: string;
    envelope: VaultEnvelope;
    syncRoomId?: string | null;
    vkB64?: string;
    accountEmail: string | null;
  }) => Promise<void> | void;
}

export function QrLoginBox({
  deviceLabel,
  locale,
  qrSize = 188,
  useExtensionServiceWorker = false,
  onExtensionPaired,
  onPaired,
}: QrLoginBoxProps) {
  const isBn = locale === 'bn';
  const sessionRef = useRef<QrPairingSession | null>(null);
  const expiresAtRef = useRef<number>(Date.now() + 180_000);
  const pairingBusyRef = useRef(false);
  const linkingRef = useRef(false);
  const onPairedRef = useRef(onPaired);
  const onExtPairedRef = useRef(onExtensionPaired);

  onPairedRef.current = onPaired;
  onExtPairedRef.current = onExtensionPaired;

  const [qrDataUrl, setQrDataUrl] = useState<string>('');
  const [qrUri, setQrUri] = useState<string>('');
  const [secondsLeft, setSecondsLeft] = useState<number>(180);
  const [linking, setLinking] = useState(false);
  const [copied, setCopied] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const renderQrImage = useCallback(
    async (uri: string, expiresAtMs: number) => {
      setQrUri(uri);
      expiresAtRef.current = expiresAtMs;
      setSecondsLeft(Math.max(1, Math.ceil((expiresAtMs - Date.now()) / 1000)));
      const url = await QRCode.toDataURL(uri, {
        width: qrSize,
        margin: 2,
        errorCorrectionLevel: 'M',
        color: { dark: '#0E1116', light: '#FFFFFF' },
      });
      setQrDataUrl(url);
    },
    [qrSize],
  );

  const startSession = useCallback(
    async (forceRefresh = false) => {
      setError(null);
      linkingRef.current = false;
      setLinking(false);
      pairingBusyRef.current = false;

      if (useExtensionServiceWorker && typeof chrome !== 'undefined' && chrome.runtime) {
        const res = await new Promise<
          RuntimeResponse<{ qrUri: string; expiresAtMs: number }>
        >((resolve) => {
          chrome.runtime.sendMessage(
            { type: 'GET_QR_PAIRING_SESSION', forceRefresh },
            (r) => resolve(r ?? { ok: false, error: 'runtime_unavailable' }),
          );
        });
        if (res.ok && res.data) {
          await renderQrImage(res.data.qrUri, res.data.expiresAtMs);
        } else {
          setError(res.error ?? 'Could not create QR session');
        }
        return;
      }

      disposeQrPairingSession(sessionRef.current);
      sessionRef.current = null;
      const sodium = await getSodium();
      const session = createQrPairingSession(sodium, deviceLabel);
      sessionRef.current = session;
      await renderQrImage(session.qrUri, session.expiresAtMs);
    },
    [deviceLabel, renderQrImage, useExtensionServiceWorker],
  );

  useEffect(() => {
    void startSession(false);
    return () => {
      disposeQrPairingSession(sessionRef.current);
      sessionRef.current = null;
    };
  }, [startSession]);

  useEffect(() => {
    const countdown = window.setInterval(() => {
      const left = Math.ceil((expiresAtRef.current - Date.now()) / 1000);
      if (left <= 0) {
        void startSession(true);
      } else {
        setSecondsLeft(left);
      }
    }, 1000);

    const runPoll = () => {
      if (pairingBusyRef.current) return;
      if (Date.now() >= expiresAtRef.current) return;
      pairingBusyRef.current = true;

      void (async () => {
        try {
          if (
            useExtensionServiceWorker &&
            typeof chrome !== 'undefined' &&
            chrome.runtime
          ) {
            const res = await new Promise<
              RuntimeResponse<{
                paired: boolean;
                snapshot?: PopupStateSnapshot;
                qrUri?: string;
                expiresAtMs?: number;
              }>
            >((resolve) => {
              chrome.runtime.sendMessage(
                { type: 'POLL_QR_PAIRING_SESSION' },
                (r) => resolve(r ?? { ok: false, error: 'runtime_unavailable' }),
              );
            });
            if (!res.ok) {
              setError(res.error ?? 'Pairing poll failed');
              return;
            }
            setError(null);
            if (res.data?.paired && res.data.snapshot) {
              linkingRef.current = true;
              setLinking(true);
              onExtPairedRef.current?.(res.data.snapshot);
            }
            return;
          }

          const s = sessionRef.current;
          if (!s) return;
          const sodium = await getSodium();
          const result = await pollQrPairingOnce(sodium, s);
          setError(null);
          if (!result) return;

          linkingRef.current = true;
          setLinking(true);
          const vkB64 = result.vaultKey
            ? toBase64(sodium, result.vaultKey)
            : undefined;
          if (result.vaultKey) {
            result.vaultKey.fill(0);
          }
          disposeQrPairingSession(sessionRef.current);
          sessionRef.current = null;
          await onPairedRef.current?.({
            deviceId: result.deviceId,
            envelope: result.envelope,
            syncRoomId: result.syncRoomId ?? null,
            vkB64,
            accountEmail: result.accountEmail,
          });
        } catch (err) {
          linkingRef.current = false;
          setLinking(false);
          setError(err instanceof Error ? err.message : 'Pairing failed');
        } finally {
          pairingBusyRef.current = false;
        }
      })();
    };

    // Poll once immediately on open (catches approvals made while extension popup was closed!)
    const initialKick = window.setTimeout(runPoll, 350);
    const poller = window.setInterval(runPoll, 2500);

    return () => {
      window.clearTimeout(initialKick);
      window.clearInterval(countdown);
      window.clearInterval(poller);
    };
  }, [startSession, useExtensionServiceWorker]);

  const mins = Math.floor(secondsLeft / 60);
  const secs = String(secondsLeft % 60).padStart(2, '0');

  const handleCopyCode = async () => {
    if (!qrUri) return;
    try {
      await navigator.clipboard.writeText(qrUri);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    } catch {
      // Ignore clipboard rejection.
    }
  };

  return (
    <div
      style={{
        background: 'var(--surface, #161B22)',
        border: '1px solid rgba(242, 177, 52, 0.42)',
        borderRadius: 16,
        padding: 14,
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        gap: 10,
        textAlign: 'center',
      }}
    >
      <div style={{ fontWeight: 700, fontSize: 14, color: 'var(--primary, #F2B134)' }}>
        {isBn
          ? '📱 QR স্ক্যান করে লগইন করুন (Gmail লাগবে না)'
          : '📱 Log in with QR Code (No Gmail needed)'}
      </div>
      <div style={{ fontSize: 12, color: 'var(--text-muted, #98A2B3)', lineHeight: 1.45 }}>
        {isBn
          ? 'মোবাইলে Talachabi খুলুন → Settings → ডিভাইস যুক্ত করুন (QR স্ক্যান)'
          : 'Open Talachabi on Mobile → Settings → Link a Device → Scan QR'}
      </div>

      {linking ? (
        <div
          style={{
            height: qrSize,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            fontSize: 13,
            color: 'var(--accent, #2DD4BF)',
            fontWeight: 600,
          }}
        >
          {isBn
            ? '🔒 এনক্রিপ্টেড ভল্ট রিসিভ ও আনলক হচ্ছে...'
            : '🔒 Receiving & unlocking encrypted vault...'}
        </div>
      ) : qrDataUrl ? (
        <div
          style={{
            background: '#FFFFFF',
            padding: 8,
            borderRadius: 14,
            border: '2px solid rgba(242, 177, 52, 0.7)',
            display: 'inline-flex',
          }}
        >
          <img
            src={qrDataUrl}
            width={qrSize}
            height={qrSize}
            alt="Talachabi QR Login Code"
            style={{ display: 'block', borderRadius: 6 }}
          />
        </div>
      ) : (
        <div style={{ height: qrSize, display: 'flex', alignItems: 'center' }}>
          ...
        </div>
      )}

      <div
        style={{
          fontSize: 12,
          color: 'var(--accent, #2DD4BF)',
          fontWeight: 600,
        }}
      >
        ●{' '}
        {isBn
          ? `স্ক্যানের অপেক্ষায় (${mins}:${secs})`
          : `Waiting for mobile scan (${mins}:${secs})`}
      </div>

      {error && (
        <div style={{ fontSize: 12, color: 'var(--danger, #F2555A)' }}>{error}</div>
      )}

      <div style={{ display: 'flex', gap: 8, width: '100%' }}>
        <button
          type="button"
          onClick={() => void startSession(true)}
          disabled={linking}
          style={{
            flex: 1,
            padding: '7px 10px',
            borderRadius: 9,
            border: '1px solid var(--border, #2A3340)',
            background: 'var(--surface2, #1F2630)',
            color: 'var(--text, #E8ECF1)',
            fontSize: 12,
            fontWeight: 600,
            cursor: 'pointer',
          }}
        >
          ↻ {isBn ? 'নতুন QR' : 'Refresh QR'}
        </button>
        <button
          type="button"
          onClick={() => void handleCopyCode()}
          disabled={linking || !qrUri}
          style={{
            flex: 1,
            padding: '7px 10px',
            borderRadius: 9,
            border: '1px solid var(--border, #2A3340)',
            background: 'var(--surface2, #1F2630)',
            color: 'var(--text, #E8ECF1)',
            fontSize: 12,
            fontWeight: 600,
            cursor: 'pointer',
          }}
        >
          {copied
            ? isBn
              ? '✓ কপি হয়েছে'
              : '✓ Copied'
            : isBn
              ? 'কোড কপি'
              : 'Copy Code'}
        </button>
      </div>
    </div>
  );
}
