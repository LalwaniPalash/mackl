import { useCallback, useEffect, useRef, useState } from 'react';
import { useGesture } from '@use-gesture/react';
import type { InputMessage, InputMode, ScreenInfo } from '../protocol.ts';
import { toLocal, toLocalDelta } from '../input/rotate.ts';
import { DOUBLE_TAP_MS, secondTouch, type TouchPoint } from '../input/tap.ts';

interface StreamViewProps {
  stream: MediaStream | null;
  screen: ScreenInfo;
  mode: InputMode;
  rotate: boolean;
  send: (msg: InputMessage) => void;
}

interface ViewTransform {
  scale: number;
  x: number;
  y: number;
}

const MIN_SCALE = 1;
const MAX_SCALE = 4;
const TRACKPAD_ACCEL = 1.6;
const SWIPE_MIN_PX = 40;
/** Fingers must spread/close this far before two fingers count as a zoom. */
const ZOOM_SPREAD_PX = 24;
/** Fingers must travel together this far before two fingers count as a scroll. */
const SCROLL_TRAVEL_PX = 12;

type TwoFingerIntent = 'undecided' | 'scroll' | 'zoom';

/**
 * Two fingers both scroll and zoom, and a scroll always changes the finger spread a little.
 * Lock the gesture to whichever motion clearly dominates first, so a scroll never zooms.
 */
function classifyTwoFinger(spreadChange: number, travel: number): TwoFingerIntent {
  const spread = Math.abs(spreadChange);
  if (spread >= ZOOM_SPREAD_PX && spread > travel) return 'zoom';
  if (travel >= SCROLL_TRAVEL_PX && travel > spread) return 'scroll';
  return 'undecided';
}

/** Three-finger swipe -> the macOS shortcut bound to that trackpad gesture (Ctrl+arrow). */
function swipeKey(dx: number, dy: number): string | null {
  if (Math.max(Math.abs(dx), Math.abs(dy)) < SWIPE_MIN_PX) return null;
  if (Math.abs(dx) > Math.abs(dy)) return dx < 0 ? 'ArrowRight' : 'ArrowLeft';
  return dy < 0 ? 'ArrowUp' : 'ArrowDown';
}

function round1(value: number): number {
  return Math.round(value * 10) / 10;
}

function round2(value: number): number {
  return Math.round(value * 100) / 100;
}

function round4(value: number): number {
  return Math.round(value * 10000) / 10000;
}

function getContainedSize(cw: number, ch: number, aspect: number): { rw: number; rh: number } {
  if (cw <= 0 || ch <= 0 || aspect <= 0) return { rw: 0, rh: 0 };
  const containerAspect = cw / ch;
  if (containerAspect > aspect) {
    return { rw: ch * aspect, rh: ch };
  }
  return { rw: cw, rh: cw / aspect };
}

function clampPan(
  x: number,
  y: number,
  scale: number,
  cw: number,
  ch: number,
  aspect: number,
): { x: number; y: number } {
  if (scale <= 1) return { x: 0, y: 0 };
  const { rw, rh } = getContainedSize(cw, ch, aspect);
  const maxX = Math.max(0, (rw * scale - cw) / 2);
  const maxY = Math.max(0, (rh * scale - ch) / 2);
  return {
    x: Math.min(Math.max(x, -maxX), maxX),
    y: Math.min(Math.max(y, -maxY), maxY),
  };
}

export function StreamView({ stream, screen, mode, rotate, send }: StreamViewProps) {
  const containerRef = useRef<HTMLDivElement>(null);
  const videoRef = useRef<HTMLVideoElement>(null);
  const [hasFirstFrame, setHasFirstFrame] = useState(false);
  const [view, setView] = useState<ViewTransform>({ scale: 1, x: 0, y: 0 });
  const [viewport, setViewport] = useState(() => ({ width: window.innerWidth, height: window.innerHeight }));
  const rotated = rotate && viewport.height > viewport.width;

  useEffect(() => {
    const updateViewport = () => setViewport({ width: window.innerWidth, height: window.innerHeight });
    window.addEventListener('resize', updateViewport);
    window.addEventListener('orientationchange', updateViewport);
    return () => {
      window.removeEventListener('resize', updateViewport);
      window.removeEventListener('orientationchange', updateViewport);
    };
  }, []);

  const viewRef = useRef<ViewTransform>({ scale: 1, x: 0, y: 0 });
  const updateView = useCallback((next: ViewTransform) => {
    viewRef.current = next;
    setView(next);
  }, []);

  const activePointersRef = useRef<Set<number>>(new Set());
  const maxTouchesRef = useRef(0);
  const totalMoveRef = useRef(0);
  const pointerStartRef = useRef<Map<number, { x: number; y: number }>>(new Map());
  const swipeSumRef = useRef({ dx: 0, dy: 0, n: 0 });
  const touchDragActiveRef = useRef(false);
  const twoFingerRef = useRef<{ intent: TwoFingerIntent; dist: number; ox: number; oy: number }>({
    intent: 'undecided',
    dist: 0,
    ox: 0,
    oy: 0,
  });

  const lastDownRef = useRef<TouchPoint | null>(null);
  const lastUpRef = useRef<TouchPoint | null>(null);
  const pendingTapTimerRef = useRef<number | null>(null);
  const tapDragStateRef = useRef<'idle' | 'bounce' | 'armed' | 'dragging'>('idle');

  const rafIdRef = useRef<number | null>(null);
  const pendingMoveByRef = useRef<{ dx: number; dy: number }>({ dx: 0, dy: 0 });
  const pendingMoveToRef = useRef<{ x: number; y: number } | null>(null);
  const pendingScrollRef = useRef<{ dx: number; dy: number }>({ dx: 0, dy: 0 });

  const getAspect = useCallback((): number => {
    const video = videoRef.current;
    if (video && video.videoWidth > 0 && video.videoHeight > 0) {
      return video.videoWidth / video.videoHeight;
    }
    if (screen.w > 0 && screen.h > 0) {
      return screen.w / screen.h;
    }
    return 1440 / 900;
  }, [screen.h, screen.w]);

  const getVideoRect = useCallback(() => {
    const el = containerRef.current;
    if (!el) return null;
    const rect = rotated
      ? { left: 0, top: 0, width: el.offsetWidth, height: el.offsetHeight }
      : el.getBoundingClientRect();
    const aspect = getAspect();
    const { rw, rh } = getContainedSize(rect.width, rect.height, aspect);
    if (rw === 0 || rh === 0) return null;

    const { scale, x: panX, y: panY } = viewRef.current;
    const width = rw * scale;
    const height = rh * scale;
    const centerX = rect.left + rect.width / 2 + panX;
    const centerY = rect.top + rect.height / 2 + panY;

    return {
      left: centerX - width / 2,
      top: centerY - height / 2,
      width,
      height,
    };
  }, [getAspect, rotated]);

  const normalizeClientPoint = useCallback(
    (clientX: number, clientY: number): { x: number; y: number } => {
      const videoRect = getVideoRect();
      if (!videoRect) return { x: 0.5, y: 0.5 };
      // Callers pass points already mapped by toLocal (onDrag): do not map twice.
      const normX = (clientX - videoRect.left) / videoRect.width;
      const normY = (clientY - videoRect.top) / videoRect.height;

      return {
        x: round4(Math.min(Math.max(normX, 0), 1)),
        y: round4(Math.min(Math.max(normY, 0), 1)),
      };
    },
    [getVideoRect],
  );

  const flushFrame = useCallback(() => {
    if (rafIdRef.current !== null) {
      window.cancelAnimationFrame(rafIdRef.current);
      rafIdRef.current = null;
    }

    const moveBy = pendingMoveByRef.current;
    if (moveBy.dx !== 0 || moveBy.dy !== 0) {
      pendingMoveByRef.current = { dx: 0, dy: 0 };
      send({ t: 'moveBy', dx: round2(moveBy.dx), dy: round2(moveBy.dy) });
    }

    const moveTo = pendingMoveToRef.current;
    if (moveTo !== null) {
      pendingMoveToRef.current = null;
      send({ t: 'move', x: moveTo.x, y: moveTo.y });
    }

    const scroll = pendingScrollRef.current;
    if (scroll.dx !== 0 || scroll.dy !== 0) {
      pendingScrollRef.current = { dx: 0, dy: 0 };
      send({ t: 'scroll', dx: round1(scroll.dx), dy: round1(scroll.dy) });
    }
  }, [send]);

  const scheduleFrame = useCallback(() => {
    if (rafIdRef.current !== null) return;
    rafIdRef.current = window.requestAnimationFrame(() => {
      rafIdRef.current = null;
      flushFrame();
    });
  }, [flushFrame]);

  /** A tap waits for a possible second one. Sends its click now; does nothing if no tap is waiting. */
  const commitTap = useCallback(() => {
    if (pendingTapTimerRef.current === null) return;
    window.clearTimeout(pendingTapTimerRef.current);
    pendingTapTimerRef.current = null;
    flushFrame();
    send({ t: 'click', b: 0, n: 1 });
  }, [flushFrame, send]);

  useEffect(() => {
    return () => {
      if (rafIdRef.current !== null) {
        window.cancelAnimationFrame(rafIdRef.current);
      }
      if (pendingTapTimerRef.current !== null) {
        window.clearTimeout(pendingTapTimerRef.current);
      }
    };
  }, []);

  useEffect(() => {
    const video = videoRef.current;
    if (!video) return;

    setHasFirstFrame(false);
    video.srcObject = stream;
    if (!stream) return;

    // iOS pauses the video in the background and may refuse autoplay (Low Power Mode). The video
    // ignores touches, so its native play button can't be tapped: resume on return and on any tap.
    const resume = () => {
      if (video.paused && document.visibilityState === 'visible') void video.play().catch(() => {});
    };
    resume();
    document.addEventListener('visibilitychange', resume);
    const container = containerRef.current;
    container?.addEventListener('pointerup', resume);
    const stopResume = () => {
      document.removeEventListener('visibilitychange', resume);
      container?.removeEventListener('pointerup', resume);
    };

    type VideoWithRvfc = HTMLVideoElement & {
      requestVideoFrameCallback?: (cb: () => void) => number;
      cancelVideoFrameCallback?: (handle: number) => void;
    };

    const rvfcVideo = video as VideoWithRvfc;
    if (typeof rvfcVideo.requestVideoFrameCallback === 'function') {
      const handle = rvfcVideo.requestVideoFrameCallback(() => {
        setHasFirstFrame(true);
      });
      return () => {
        rvfcVideo.cancelVideoFrameCallback?.(handle);
        stopResume();
      };
    }

    if (video.readyState >= HTMLMediaElement.HAVE_CURRENT_DATA) {
      setHasFirstFrame(true);
      return stopResume;
    }

    const onLoadedData = () => {
      setHasFirstFrame(true);
    };
    video.addEventListener('loadeddata', onLoadedData);
    return () => {
      video.removeEventListener('loadeddata', onLoadedData);
      stopResume();
    };
  }, [stream]);

  const bind = useGesture(
    {
      onDrag: ({ first, last, tap, touches, pinching, delta: [rawDx, rawDy], xy: [rawCx, rawCy] }) => {
        const { x: dx, y: dy } = toLocalDelta({ x: rawDx, y: rawDy }, rotated);
        const { x: cx, y: cy } = toLocal({ x: rawCx, y: rawCy }, rotated, viewport.width);
        totalMoveRef.current += Math.hypot(dx, dy);

        if (pinching || touches > 1) {
          if (touches === 2 && twoFingerRef.current.intent === 'scroll' && (dx !== 0 || dy !== 0)) {
            const current = viewRef.current;
            const el = containerRef.current;
            if (current.scale > 1.02 && el) {
              const rect = rotated
                ? { width: el.offsetWidth, height: el.offsetHeight }
                : el.getBoundingClientRect();
              const clamped = clampPan(
                current.x + dx,
                current.y + dy,
                current.scale,
                rect.width,
                rect.height,
                getAspect(),
              );
              updateView({ scale: current.scale, x: clamped.x, y: clamped.y });
            } else {
              pendingScrollRef.current.dx += dx;
              pendingScrollRef.current.dy += -dy;
              scheduleFrame();
            }
          }
          return;
        }

        if (maxTouchesRef.current > 1) {
          return;
        }

        if (tap) {
          // use-gesture emits a tap once, on release, and leaves `last` unset.
          if (tapDragStateRef.current === 'bounce') {
            tapDragStateRef.current = 'idle';
          } else if (mode === 'touch') {
            flushFrame();
            const pt = normalizeClientPoint(cx, cy);
            send({ t: 'move', x: pt.x, y: pt.y });
            send({ t: 'click', b: 0, n: 1 });
          } else if (tapDragStateRef.current === 'armed') {
            tapDragStateRef.current = 'idle';
            flushFrame();
            // A finger that came back to rest is not the second half of a double tap.
            const held = (lastUpRef.current?.t ?? 0) - (lastDownRef.current?.t ?? 0);
            send({ t: 'click', b: 0, n: held <= DOUBLE_TAP_MS ? 2 : 1 });
          } else {
            commitTap();
            pendingTapTimerRef.current = window.setTimeout(commitTap, DOUBLE_TAP_MS);
          }
          return;
        }

        if (mode === 'trackpad') {
          commitTap(); // click before the cursor leaves the spot
          if (tapDragStateRef.current === 'armed') {
            tapDragStateRef.current = 'dragging';
            flushFrame();
            send({ t: 'down', b: 0 });
          }

          if (dx !== 0 || dy !== 0) {
            const videoRect = getVideoRect();
            const scaleFactor =
              videoRect && videoRect.width > 0
                ? (screen.w / videoRect.width) * TRACKPAD_ACCEL
                : TRACKPAD_ACCEL;
            pendingMoveByRef.current.dx += dx * scaleFactor;
            pendingMoveByRef.current.dy += dy * scaleFactor;
            scheduleFrame();
          }

          if (last && tapDragStateRef.current === 'dragging') {
            tapDragStateRef.current = 'idle';
            flushFrame();
            send({ t: 'up', b: 0 });
          }
          return;
        }

        const pt = normalizeClientPoint(cx, cy);
        // On release handlePointerEnd has already sent `up`; pressing again here would click at the drop point.
        if (!touchDragActiveRef.current && last) return;
        if (first || !touchDragActiveRef.current) {
          touchDragActiveRef.current = true;
          flushFrame();
          send({ t: 'move', x: pt.x, y: pt.y });
          send({ t: 'down', b: 0 });
        } else if (dx !== 0 || dy !== 0) {
          pendingMoveToRef.current = pt;
          scheduleFrame();
        }

        if (last && touchDragActiveRef.current) {
          touchDragActiveRef.current = false;
          flushFrame();
          send({ t: 'up', b: 0 });
        }
      },

      onPinch: ({ first, last, offset: [rawScale], origin: [rawOx, rawOy], da: [dist], memo }) => {
        const el = containerRef.current;
        if (!el) return memo;
        const rect = rotated
          ? { left: 0, top: 0, width: el.offsetWidth, height: el.offsetHeight }
          : el.getBoundingClientRect();
        const { x: ox, y: oy } = toLocal({ x: rawOx, y: rawOy }, rotated, viewport.width);
        const aspect = getAspect();

        const nextScale = Math.min(Math.max(rawScale, MIN_SCALE), MAX_SCALE);

        const freshMemo = {
          lastOrigin: [ox, oy] as [number, number],
          lastScale: viewRef.current.scale,
        };

        if (first) {
          twoFingerRef.current = { intent: 'undecided', dist, ox, oy };
          return freshMemo;
        }

        const lock = twoFingerRef.current;
        if (lock.intent === 'undecided') {
          lock.intent = classifyTwoFinger(dist - lock.dist, Math.hypot(ox - lock.ox, oy - lock.oy));
        }
        if (lock.intent !== 'zoom') return freshMemo;

        const prev = (memo as { lastOrigin: [number, number]; lastScale: number } | undefined) ?? {
          lastOrigin: [ox, oy],
          lastScale: viewRef.current.scale,
        };

        const current = viewRef.current;
        const scaleRatio = nextScale / (prev.lastScale || 1);
        const relOx = ox - (rect.left + rect.width / 2);
        const relOy = oy - (rect.top + rect.height / 2);

        const nextX = relOx - (relOx - current.x) * scaleRatio + (ox - prev.lastOrigin[0]);
        const nextY = relOy - (relOy - current.y) * scaleRatio + (oy - prev.lastOrigin[1]);

        if (last && nextScale < 1.04) {
          updateView({ scale: 1, x: 0, y: 0 });
        } else {
          const clamped = clampPan(nextX, nextY, nextScale, rect.width, rect.height, aspect);
          updateView({ scale: nextScale, x: clamped.x, y: clamped.y });
        }

        return {
          lastOrigin: [ox, oy] as [number, number],
          lastScale: nextScale,
        };
      },
    },
    {
      drag: {
        filterTaps: true,
        threshold: 4,
      },
      pinch: {
        scaleBounds: { min: MIN_SCALE, max: MAX_SCALE },
        from: () => [viewRef.current.scale, 0],
      },
    },
  );

  const handlePointerDown = (event: React.PointerEvent<HTMLDivElement>) => {
    const isFirstPointer = activePointersRef.current.size === 0;
    if (isFirstPointer) {
      maxTouchesRef.current = 0;
      totalMoveRef.current = 0;

      const down = { t: event.timeStamp, x: event.clientX, y: event.clientY };
      const kind = secondTouch(lastUpRef.current, down);
      lastDownRef.current = down;
      if (kind === 'bounce') {
        tapDragStateRef.current = 'bounce';
      } else if (kind === 'second' && pendingTapTimerRef.current !== null) {
        window.clearTimeout(pendingTapTimerRef.current);
        pendingTapTimerRef.current = null;
        tapDragStateRef.current = 'armed';
      } else {
        commitTap();
        tapDragStateRef.current = 'idle';
      }
    } else {
      commitTap();
      if (tapDragStateRef.current === 'dragging') {
        tapDragStateRef.current = 'idle';
        flushFrame();
        send({ t: 'up', b: 0 });
      } else {
        if (tapDragStateRef.current === 'armed') send({ t: 'click', b: 0, n: 1 }); // the tap before these fingers
        tapDragStateRef.current = 'idle';
      }
    }

    if (isFirstPointer) swipeSumRef.current = { dx: 0, dy: 0, n: 0 };
    pointerStartRef.current.set(
      event.pointerId,
      toLocal({ x: event.clientX, y: event.clientY }, rotated, viewport.width),
    );
    activePointersRef.current.add(event.pointerId);
    maxTouchesRef.current = Math.max(maxTouchesRef.current, activePointersRef.current.size);
  };

  const handlePointerEnd = (event: React.PointerEvent<HTMLDivElement>) => {
    activePointersRef.current.delete(event.pointerId);
    lastUpRef.current = { t: event.timeStamp, x: event.clientX, y: event.clientY };
    const start = pointerStartRef.current.get(event.pointerId);
    pointerStartRef.current.delete(event.pointerId);
    if (start) {
      const sum = swipeSumRef.current;
      swipeSumRef.current = {
        dx: sum.dx + toLocal({ x: event.clientX, y: event.clientY }, rotated, viewport.width).x - start.x,
        dy: sum.dy + toLocal({ x: event.clientX, y: event.clientY }, rotated, viewport.width).y - start.y,
        n: sum.n + 1,
      };
    }
    if (activePointersRef.current.size === 0) {
      const sum = swipeSumRef.current;
      const key =
        maxTouchesRef.current === 3 && sum.n > 0 ? swipeKey(sum.dx / sum.n, sum.dy / sum.n) : null;
      if (key) {
        flushFrame();
        send({ t: 'key', code: key, down: true, mods: ['ctrl'] });
        send({ t: 'key', code: key, down: false, mods: ['ctrl'] });
      }
      if (tapDragStateRef.current === 'dragging') {
        tapDragStateRef.current = 'idle';
        flushFrame();
        send({ t: 'up', b: 0 });
      }
      if (touchDragActiveRef.current) {
        touchDragActiveRef.current = false;
        flushFrame();
        send({ t: 'up', b: 0 });
      }
      if (maxTouchesRef.current === 2 && totalMoveRef.current < 10) {
        flushFrame();
        send({ t: 'click', b: 1, n: 1 });
      }
      if (event.type === 'pointercancel') {
        tapDragStateRef.current = 'idle';
      }
      maxTouchesRef.current = 0;
      totalMoveRef.current = 0;
      twoFingerRef.current = { intent: 'undecided', dist: 0, ox: 0, oy: 0 };
    }
  };

  // Our handlers must not replace use-gesture's own pointer handlers: call both.
  const gesture = bind();

  return (
    <div
      ref={containerRef}
      {...gesture}
      onPointerDown={(event) => {
        handlePointerDown(event);
        gesture.onPointerDown?.(event);
      }}
      onPointerUp={(event) => {
        handlePointerEnd(event);
        gesture.onPointerUp?.(event);
      }}
      onPointerCancel={(event) => {
        handlePointerEnd(event);
        gesture.onPointerCancel?.(event);
      }}
      className="stream-viewport"
      role="application"
      aria-label="Mac display stream"
      style={
        rotated
          ? {
              position: 'fixed',
              top: 0,
              left: viewport.width,
              width: viewport.height,
              height: viewport.width,
              transformOrigin: '0 0',
              transform: 'rotate(90deg)',
            }
          : undefined
      }
    >
      <video
        ref={videoRef}
        autoPlay
        playsInline
        muted
        className="stream-video"
        style={{
          opacity: hasFirstFrame ? 1 : 0,
          transform: `translate3d(${view.x}px, ${view.y}px, 0) scale(${view.scale})`,
          transition: 'opacity var(--duration-sheet) var(--ease)',
        }}
      />
    </div>
  );
}
