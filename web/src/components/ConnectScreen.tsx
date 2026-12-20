import type { SessionError, SessionState } from '../net/session.ts';
import { pairFromText } from '../net/token.ts';

interface ConnectScreenProps {
  state: Exclude<SessionState, 'live'>;
  macName: string | null;
  lastSeen: number | null;
  retryInSeconds: number | null;
  error: SessionError | null;
  onRetry: () => void;
  onConnect: () => void;
  onMacs: () => void;
}

function formatRelativeTime(timestampMs: number): string {
  const diffSec = Math.max(0, Math.floor((Date.now() - timestampMs) / 1000));
  if (diffSec < 10) return 'just now';
  if (diffSec < 60) return `${diffSec} s ago`;
  const diffMin = Math.floor(diffSec / 60);
  if (diffMin < 60) return `${diffMin} min ago`;
  const diffHours = Math.floor(diffMin / 60);
  if (diffHours < 24) return `${diffHours} h ago`;
  const diffDays = Math.floor(diffHours / 24);
  return `${diffDays} d ago`;
}

function ConnectActions({ onRetry, onMacs }: { onRetry: () => void; onMacs: () => void }) {
  return (
    <div className="connect-actions">
      <button type="button" className="connect-retry-btn" onClick={onRetry}>Try again</button>
      <button type="button" className="connect-retry-btn" onClick={onMacs}>Macs</button>
    </div>
  );
}

export function ConnectScreen({
  state,
  macName,
  lastSeen,
  retryInSeconds,
  error,
  onRetry,
  onConnect,
  onMacs,
}: ConnectScreenProps) {
  const displayName = macName ?? 'Mac';

  if (state === 'error' && error?.code === 'auth') {
    return (
      <main className="connect-screen">
        <div className="connect-block">
          <p className="connect-status">Not paired. Open the pairing link, or paste it here.</p>
          <form
            className="connect-pair-form"
            onSubmit={(event) => {
              event.preventDefault();
              const field = event.currentTarget.elements.namedItem('link');
              if (field instanceof HTMLInputElement && pairFromText(field.value)) {
                window.location.reload();
              }
            }}
          >
            <input
              name="link"
              className="connect-pair-input"
              placeholder="Pairing link"
              autoCapitalize="off"
              autoCorrect="off"
              spellCheck={false}
            />
            <button type="submit" className="connect-retry-btn">
              Pair
            </button>
          </form>
        </div>
      </main>
    );
  }

  if (state === 'error' && error?.code === 'permission') {
    return (
      <main className="connect-screen">
        <div className="connect-block">
          <h1 className="connect-title">{displayName}</h1>
          <div className="connect-meta-stack">
            <p className="connect-status">Mackl needs Screen Recording and Accessibility. Grant them in the Mac&apos;s menu bar panel.</p>
          </div>
          <ConnectActions onRetry={onRetry} onMacs={onMacs} />
        </div>
      </main>
    );
  }

  if (state === 'error') {
    const message =
      error?.code === 'paused'
        ? 'Mackl is off on this Mac. Turn it on from the menu bar.'
        : error?.code === 'busy'
        ? 'Another phone is using this Mac.'
        : error?.code === 'capture'
          ? "The Mac's screen is off. Open the lid or plug in a display."
          : error?.message || 'Connection error';

    return (
      <main className="connect-screen">
        <div className="connect-block">
          <h1 className="connect-title">{displayName}</h1>
          <p className="connect-status">{message}</p>
          <ConnectActions onRetry={onRetry} onMacs={onMacs} />
        </div>
      </main>
    );
  }

  if (state === 'offline') {
    const seconds = retryInSeconds ?? 5;
    return (
      <main className="connect-screen">
        <div className="connect-block">
          <h1 className="connect-title">Can&apos;t reach {displayName}</h1>
          <div className="connect-meta-stack">
            {lastSeen !== null ? (
              <p className="connect-status">Last seen {formatRelativeTime(lastSeen)}</p>
            ) : null}
            <p className="connect-status">Check that Tailscale is on, on both.</p>
            <p className="connect-status">Retrying in {seconds} s</p>
          </div>
          <ConnectActions onRetry={onRetry} onMacs={onMacs} />
        </div>
      </main>
    );
  }

  if (state === 'disconnected') {
    return (
      <main className="connect-screen">
        <div className="connect-block">
          <h1 className="connect-title">{displayName}</h1>
          <p className="connect-status">Disconnected</p>
          <ConnectActions onRetry={onConnect} onMacs={onMacs} />
        </div>
      </main>
    );
  }

  return (
    <main className="connect-screen">
      <div className="connect-block">
        <h1 className="connect-title">{displayName}</h1>
        <p className="connect-status">Connecting to {displayName}</p>
        <div className="connect-hairline-track" aria-hidden="true">
          <div className="connect-hairline-bar" />
        </div>
      </div>
    </main>
  );
}
