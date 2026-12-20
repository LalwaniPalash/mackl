import type { StatusMessage } from '../protocol.ts';

interface StatusLineProps {
  status: StatusMessage | null;
  rtt: number | null;
}

export function StatusLine({ status, rtt }: StatusLineProps) {
  const parts: string[] = ['Connected'];

  if (status) {
    parts.push(`${status.fps} fps`);
  }

  if (rtt !== null) {
    parts.push(`${rtt} ms`);
  }

  if (status) {
    parts.push(`battery ${status.battery}%${status.charging ? ', charging' : ''}`);
  }

  return <div className="status-line">{parts.join(' · ')}</div>;
}
