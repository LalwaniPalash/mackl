import { useCallback, useEffect, useRef, useState } from 'react';
import { useDrag } from '@use-gesture/react';
import { SlidersHorizontal } from 'lucide-react';

interface HandleProps {
  open: boolean;
  onToggle: () => void;
  ariaLabel?: string;
  /** Height of a bar docked at the bottom (key row) that the handle must stay above. */
  bottomInset?: number;
}

type Edge = 'top' | 'right' | 'bottom' | 'left';

interface Point {
  x: number;
  y: number;
}

const HANDLE_SIZE = 44;
const EDGE_MARGIN = 12;
const IDLE_MS = 3000;

let bottomInsetPx = 0;

function readSafeBounds() {
  const styles = getComputedStyle(document.documentElement);
  const sat = parseFloat(styles.getPropertyValue('--sat')) || 0;
  const sar = parseFloat(styles.getPropertyValue('--sar')) || 0;
  const sab = parseFloat(styles.getPropertyValue('--sab')) || 0;
  const sal = parseFloat(styles.getPropertyValue('--sal')) || 0;

  const minX = sal + EDGE_MARGIN;
  const maxX = Math.max(minX, window.innerWidth - sar - EDGE_MARGIN - HANDLE_SIZE);
  const minY = sat + EDGE_MARGIN;
  // The visual viewport shrinks when the iOS keyboard is up; stay above it and any docked bar.
  const viewHeight = window.visualViewport?.height ?? window.innerHeight;
  const bottomClear = bottomInsetPx + sab;
  const maxY = Math.max(minY, viewHeight - bottomClear - EDGE_MARGIN - HANDLE_SIZE);

  return { minX, maxX, minY, maxY };
}

function clampToBounds(x: number, y: number): Point {
  const { minX, maxX, minY, maxY } = readSafeBounds();
  return {
    x: Math.min(Math.max(x, minX), maxX),
    y: Math.min(Math.max(y, minY), maxY),
  };
}

function snapToNearestEdge(x: number, y: number): { edge: Edge; pos: Point } {
  const { minX, maxX, minY, maxY } = readSafeBounds();
  const clamped = clampToBounds(x, y);

  const distances: Array<{ edge: Edge; dist: number; pos: Point }> = [
    { edge: 'left', dist: clamped.x - minX, pos: { x: minX, y: clamped.y } },
    { edge: 'right', dist: maxX - clamped.x, pos: { x: maxX, y: clamped.y } },
    { edge: 'top', dist: clamped.y - minY, pos: { x: clamped.x, y: minY } },
    { edge: 'bottom', dist: maxY - clamped.y, pos: { x: clamped.x, y: maxY } },
  ];

  distances.sort((a, b) => a.dist - b.dist);
  return { edge: distances[0].edge, pos: distances[0].pos };
}

function positionForEdge(edge: Edge, current: Point): Point {
  const { minX, maxX, minY, maxY } = readSafeBounds();
  const clamped = clampToBounds(current.x, current.y);
  switch (edge) {
    case 'left':
      return { x: minX, y: clamped.y };
    case 'right':
      return { x: maxX, y: clamped.y };
    case 'top':
      return { x: clamped.x, y: minY };
    case 'bottom':
      return { x: clamped.x, y: maxY };
  }
}

export function Handle({
  open,
  onToggle,
  ariaLabel = 'Open controls',
  bottomInset = 0,
}: HandleProps) {
  const [pos, setPos] = useState<Point>(() => {
    if (typeof window === 'undefined') return { x: 0, y: 0 };
    const { maxX, maxY } = readSafeBounds();
    return { x: maxX, y: maxY };
  });
  const [dragging, setDragging] = useState(false);
  // Slide only for the snap after a drag. Animating a resize leaves the handle off-screen for
  // a few frames after rotation; iOS refits the page to it and fires resize again (shake loop).
  const [snapAnim, setSnapAnim] = useState(false);
  const [idle, setIdle] = useState(false);

  const edgeRef = useRef<Edge>('bottom');
  const posRef = useRef(pos);
  const idleTimerRef = useRef<number | null>(null);

  const updatePos = useCallback((next: Point) => {
    posRef.current = next;
    setPos(next);
  }, []);

  const scheduleIdle = useCallback(() => {
    if (idleTimerRef.current !== null) {
      window.clearTimeout(idleTimerRef.current);
    }
    idleTimerRef.current = window.setTimeout(() => {
      setIdle(true);
    }, IDLE_MS);
  }, []);

  const wakeHandle = useCallback(() => {
    setIdle(false);
    scheduleIdle();
  }, [scheduleIdle]);

  useEffect(() => {
    if (open) {
      if (idleTimerRef.current !== null) {
        window.clearTimeout(idleTimerRef.current);
        idleTimerRef.current = null;
      }
      return;
    }

    scheduleIdle();
    return () => {
      if (idleTimerRef.current !== null) {
        window.clearTimeout(idleTimerRef.current);
        idleTimerRef.current = null;
      }
    };
  }, [open, scheduleIdle]);

  useEffect(() => {
    // ponytail: module-level inset, fine while there is one Handle on screen.
    bottomInsetPx = bottomInset;
    const handleResize = () => {
      const next = positionForEdge(edgeRef.current, posRef.current);
      posRef.current = next;
      setSnapAnim(false);
      setPos(next);
    };
    const frame = window.requestAnimationFrame(handleResize);
    const vv = window.visualViewport;
    window.addEventListener('resize', handleResize);
    vv?.addEventListener('resize', handleResize);
    return () => {
      window.cancelAnimationFrame(frame);
      window.removeEventListener('resize', handleResize);
      vv?.removeEventListener('resize', handleResize);
    };
  }, [bottomInset]);

  const draggedRef = useRef(false);

  const bind = useDrag(
    ({ first, last, tap, movement: [mx, my], memo }) => {
      wakeHandle();

      if (tap) {
        // Taps are handled by onClick; use-gesture only owns real drags.
        if (last) setDragging(false);
        return memo;
      }
      draggedRef.current = true;

      const origin: Point = first ? posRef.current : (memo as Point);

      if (first) {
        setDragging(true);
      }

      const next = clampToBounds(origin.x + mx, origin.y + my);
      if (last) {
        setDragging(false);
        setSnapAnim(true);
        const snapped = snapToNearestEdge(next.x, next.y);
        edgeRef.current = snapped.edge;
        updatePos(snapped.pos);
      } else {
        updatePos(next);
      }

      return origin;
    },
    {
      filterTaps: true,
      threshold: 4,
    },
  );

  const effectiveIdle = open ? false : idle;
  const opacity = open || dragging ? 0.85 : effectiveIdle ? 0.15 : 0.4;

  return (
    <button
      {...bind()}
      type="button"
      className="mackl-handle"
      aria-label={ariaLabel}
      aria-expanded={open}
      onPointerEnter={wakeHandle}
      onPointerDownCapture={() => {
        draggedRef.current = false;
      }}
      onClick={() => {
        if (!draggedRef.current) onToggle();
      }}
      style={{
        // min() keeps it on screen between a rotation and the resize event that re-places it.
        transform: `translate3d(min(${pos.x}px, 100vw - ${HANDLE_SIZE}px), min(${pos.y}px, 100dvh - ${HANDLE_SIZE}px), 0)`,
        opacity,
        transition:
          dragging || !snapAnim
            ? 'opacity var(--duration-control) var(--ease)'
          : 'transform var(--duration-control) var(--ease), opacity var(--duration-control) var(--ease)',
      }}
    >
      <SlidersHorizontal size={20} strokeWidth={1.75} aria-hidden="true" />
    </button>
  );
}
