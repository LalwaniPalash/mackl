import { useEffect, useState } from 'react';
import type { Mac } from '../net/macs.ts';

interface MacFile { dir: 'downloads' | 'desktop'; name: string; size: number; mtime: number }

const headers = (mac: Mac) => ({ Authorization: `Bearer ${mac.token}` });

function upload(file: File, mac: Mac, onProgress: (value: number) => void): Promise<string> {
  return new Promise((resolve, reject) => {
    const request = new XMLHttpRequest();
    request.open('POST', `${mac.url}/api/upload?name=${encodeURIComponent(file.name)}`);
    Object.entries(headers(mac)).forEach(([key, value]) => request.setRequestHeader(key, value));
    request.upload.onprogress = (event) => { if (event.lengthComputable) onProgress(event.loaded / event.total); };
    request.onload = () => request.status === 200 ? resolve(JSON.parse(request.responseText).saved) : reject(new Error(`Upload failed (${request.status})`));
    request.onerror = () => reject(new Error('Upload failed'));
    request.send(file);
  });
}

function formatSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 ** 2) return `${Math.round(bytes / 1024)} KB`;
  return `${(bytes / 1024 ** 2).toFixed(1)} MB`;
}

export function Files({ mac }: { mac: Mac }) {
  const [items, setItems] = useState<MacFile[]>([]);
  const [note, setNote] = useState('');
  const refresh = () => fetch(`${mac.url}/api/files`, { headers: headers(mac) }).then((response) => response.json()).then((value: { files: MacFile[] }) => setItems(value.files));
  useEffect(() => { void refresh(); }, []);

  const send = async (event: React.ChangeEvent<HTMLInputElement>) => {
    for (const file of Array.from(event.target.files ?? [])) {
      try {
        const saved = await upload(file, mac, (value) => setNote(`Sending ${file.name} ${Math.round(value * 100)}%`));
        setNote(`Saved ${saved}`);
      } catch (error) { setNote(error instanceof Error ? error.message : 'Upload failed'); }
    }
    event.target.value = '';
    void refresh();
  };

  const fetchFile = async (item: MacFile) => {
    if (item.size > 200 * 1024 ** 2 && !window.confirm(`Download ${formatSize(item.size)} to the phone?`)) return;
    const response = await fetch(`${mac.url}/api/file?dir=${item.dir}&name=${encodeURIComponent(item.name)}`, { headers: headers(mac) });
    if (!response.ok) { setNote('Download failed'); return; }
    const blob = await response.blob();
    const file = new File([blob], item.name, { type: blob.type });
    // iOS may refuse share() after the await (tap no longer counts); fall back to a download link.
    if (navigator.canShare?.({ files: [file] })) {
      try { await navigator.share({ files: [file] }); return; } catch (error) {
        if (error instanceof DOMException && error.name === 'AbortError') return;
      }
    }
    const link = document.createElement('a');
    link.href = URL.createObjectURL(blob); link.download = item.name; link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 60_000);
  };

  return <div className="files-panel">
    <label className="files-send sheet-text-btn">
      Send to Mac
      <input type="file" multiple onChange={(event) => void send(event)} />
    </label>
    {note && <div className="sheet-clip-note">{note}</div>}
    {(['downloads', 'desktop'] as const).map((dir) => <div key={dir}>
      <div className="files-heading">{dir === 'downloads' ? 'Downloads' : 'Desktop'}</div>
      {items.filter((item) => item.dir === dir).map((item) => <button className="files-item" type="button" key={`${dir}/${item.name}`} onClick={() => void fetchFile(item)}>
        <span>{item.name}</span><small>{formatSize(item.size)}</small>
      </button>)}
    </div>)}
  </div>;
}
