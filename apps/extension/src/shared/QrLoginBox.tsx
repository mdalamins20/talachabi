import { useCallback, useEffect, useRef, useState } from 'react';
import QRCode from 'qrcode';
import { getSodium, toBase64 } from '../crypto/coreCrypto';
import {
  createQrPairingSession,
  disposeQrPairingSession,
  pollQrPairingOnce,
  type QrPairingSession,
} from '../sync/qrPairing';
import type { VaultEnvelope } from '../vault/types';

interface QrLoginBoxProps {
  deviceLabel: string;
  locale: 'en' | 'bn';
  qrSize?: number;
  onPaired: (result: {
    envelope: VaultEnvelope;
    vkB64: string;
    accountEmail: string | null;
  }) => Promise<void> | void;
}

export function QrLoginBox({
  deviceLabel,
  locale,
  qrSize = 188,
  onPaired,
}: QrLoginBoxProps) {
  const isBn = locale === 'bn';
  const sessionRef = useRef<QrPairingSession | null>(null);
  const pairingBusyRef = useRef(false);

  const [qrDataUrl, setQrDataUrl] = useState<string>('');
  const [qrUri, setQrUri] = useState<string>('');
  const [secondsLeft, setSecondsLeft] = useState<number>(180);
  const [linking, setLinking] = useState(false);
  const [copied, setCopied] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const startFreshSession = useCallback(async () => {
    disposeQrPairingSession(sessionRef.current);
    sessionRef.current = null;
    pairingBusyRef.current = false;
    setError(null);
    setLinking(false);

    const sodium = await getSodium();
    const session = createQrPairingSession(sodium, deviceLabel);
    sessionRef.current = session;
    setQrUri(session.qrUri);
    setSecondsLeft(Math.ceil((session.expiresAtMs - Date.now()) / 1000));

    const url = await QRCode.toDataURL(session.qrUri, {
      width: qrSize,
      margin: 2,
      errorCorrectionLevel: 'M',
      color: {
        dark: '#0E1116',
        light: '#FFFFFF',
      },
    });
    setQrDataUrl(url);
  }, [deviceLabel, qrSize]);

  useEffect(() => {
    void startFreshSession();
    return () => {
      disposeQrPairingSession(sessionRef.current);
      sessionRef.current = null;
    };
  }, [startFreshSession]);

  useEffect(() => {
    const countdown = window.setInterval(() => {
      const s = sessionRef.current;
      if (!s) return;
      const left = Math.ceil((s.expiresAtMs - Date.now()) / 1000);
      if (left <= 0) {
        void startFreshSession();
      } else {
        setSecondsLeft(left);
      }
    }, 1000);

    const poller = window.setInterval(() => {
      const s = sessionRef.current;
      if (!s || pairingBusyRef.current) return;
      if (Date.now() >= s.expiresAtMs) return;
      pairingBusyRef.current = true;

      void (async () => {
        try {
          const sodium = await getSodium();
          const result = await pollQrPairingOnce(sodium, s);
          if (!result) return;

          setLinking(true);
          const vkB64 = toBase64(sodium, result.vaultKey);
          disposeQrPairingSession(sessionRef.current);
          sessionRef.current = null;
          await onPaired({
            envelope: result.envelope,
            vkB64,
            accountEmail: result.accountEmail,
          });
        } catch {
          // Transient poll failures simply retry on next tick unless unsealing failed.
        } finally {
          pairingBusyRef.current = false;
        }
      })();
    }, 2500);

    return () => {
      window.clearInterval(countdown);
      window.clearInterval(poller);
    };
  }, [onPaired, startFreshSession]);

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
          onClick={() => void startFreshSession()}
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
