export interface Point {
  x: number;
  y: number;
}

export function toLocal(point: Point, rotated: boolean, viewportWidth: number): Point {
  return rotated ? { x: point.y, y: viewportWidth - point.x } : point;
}

export function toLocalDelta(delta: Point, rotated: boolean): Point {
  return rotated ? { x: delta.y, y: -delta.x } : delta;
}
