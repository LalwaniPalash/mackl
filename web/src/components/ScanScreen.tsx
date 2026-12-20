import { useEffect, useRef, useState } from 'react';
import { parsePairingLink, type Mac } from '../net/macs.ts';

const SCAN_EVERY_MS = 120;
/** Side of the square handed to the decoder: enough for a pairing code at arm's length, still quick on a phone. */
const SCAN_PX = 800;

interface ScanScreenProps {
  onFound: (pairing: Omit<Mac, 'name'>) => void;
  onClose: () => void;
}

/** Reads the pairing code off the Mac's panel with the camera. iOS Safari has no BarcodeDetector, so jsQR decodes. */
export function ScanScreen({ onFound, onClose }: ScanScreenProps) {
  const videoRef = useRef<HTMLVideoElement>(null);
  const handlers = useRef({ onFound, onClose });
  handlers.current = { onFound, onClose };
  const [note, setNote] = useState("Point at the code in Mackl's panel on your Mac.");

  useEffect(() => {
    let alive = true;
    let timer = 0;
    let camera: MediaStream | null = null;

    const start = async () => {
      const [{ default: decode }, stream] = await Promise.all([
        import('jsqr'),
        navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment', width: { ideal: 1920 } } }),
      ]);
      const video = videoRef.current;
      if (!alive || !video) {
        stream.getTracks().forEach((track) => track.stop());
        return;
      }
      camera = stream;
      video.srcObject = stream;
      await video.play();
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = SCAN_PX;
      const context = canvas.getContext('2d', { willReadFrequently: true });

      const scan = () => {
        if (!alive || !context) return;
        const side = Math.min(video.videoWidth, video.videoHeight);
        if (side > 0) {
          context.drawImage(video, (video.videoWidth - side) / 2, (video.videoHeight - side) / 2, side, side, 0, 0, SCAN_PX, SCAN_PX);
          const image = context.getImageData(0, 0, SCAN_PX, SCAN_PX);
          const code = decode(image.data, SCAN_PX, SCAN_PX, { inversionAttempts: 'dontInvert' });
          const pairing = code?.data ? parsePairingLink(code.data) : null;
          if (pairing) {
            handlers.current.onFound(pairing);
            return;
          }
          if (code?.data) setNote("That is not a Mackl code. Click Mackl in the Mac's menu bar to see it.");
        }
        timer = window.setTimeout(scan, SCAN_EVERY_MS);
      };
      scan();
    };

    start().catch((error: unknown) => {
      if (!alive) return;
      const denied = error instanceof DOMException && error.name === 'NotAllowedError';
      setNote(denied
        ? 'Mackl may not use the camera. Close this, try again and tap Allow, or paste the pairing link.'
        : 'The camera did not start. Paste the pairing link instead.');
    });

    const closeWhenHidden = () => { if (document.visibilityState === 'hidden') handlers.current.onClose(); };
    document.addEventListener('visibilitychange', closeWhenHidden);
    return () => {
      alive = false;
      window.clearTimeout(timer);
      document.removeEventListener('visibilitychange', closeWhenHidden);
      camera?.getTracks().forEach((track) => track.stop());
    };
  }, []);

  return (
    <div className="scan-screen" role="dialog" aria-modal="true" aria-label="Scan code">
      <video ref={videoRef} playsInline muted />
      <div className="scan-frame" aria-hidden="true" />
      <button type="button" className="scan-cancel" onClick={onClose} autoFocus>Cancel</button>
      <p role="status">{note}</p>
    </div>
  );
}
