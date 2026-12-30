import { RoutePoint } from './models';

/** A stretch of accepted points without an interruption. */
export interface Stretch {
  points: TimedPoint[];
}

export interface TimedPoint extends RoutePoint {
  at: number; // event_time in milliseconds
  /** Where to draw it. The recorded place stays in latitude and longitude. */
  drawn: [number, number];
}

export interface Gap {
  from: TimedPoint;
  to: TimedPoint;
  /** The phone kept no session open in between, so nothing was expected. */
  stopped: boolean;
}

export interface Track {
  stretches: Stretch[];
  gaps: Gap[];
  notCounted: TimedPoint[];
  start: number;
  end: number;
}

export interface Position {
  latitude: number;
  longitude: number;
  /** The last recorded point at or before this moment. */
  point: TimedPoint;
}

/** Splits a day's points where the route is unknown. Points must be in time order. */
export function buildTrack(points: RoutePoint[]): Track | null {
  const timed = points.map((point) => ({
    ...point,
    at: Date.parse(point.event_time),
    drawn: point.line ?? ([point.latitude, point.longitude] as [number, number]),
  }));
  const stretches: Stretch[] = [];
  const gaps: Gap[] = [];
  let previous: TimedPoint | undefined;
  for (const point of timed) {
    if (point.status !== 'ACCEPTED') continue;
    const newSession = previous?.session_id !== point.session_id;
    if (!previous || newSession || point.gap_before) {
      if (previous) gaps.push({ from: previous, to: point, stopped: newSession });
      stretches.push({ points: [] });
    }
    stretches[stretches.length - 1].points.push(point);
    previous = point;
  }
  if (!timed.length) return null;
  return {
    stretches,
    gaps,
    notCounted: timed.filter((point) => point.status !== 'ACCEPTED'),
    start: stretches[0]?.points[0].at ?? timed[0].at,
    end: previous?.at ?? timed[timed.length - 1].at,
  };
}

/** Where the engineer was at a moment, or null inside a gap: the route there is not known. */
export function positionAt(track: Track, at: number): Position | null {
  for (const { points } of track.stretches) {
    if (at < points[0].at || at > points[points.length - 1].at) continue;
    let low = 0;
    let high = points.length - 1;
    while (low < high) {
      const middle = Math.ceil((low + high) / 2);
      if (points[middle].at <= at) low = middle;
      else high = middle - 1;
    }
    const point = points[low];
    const next = points[low + 1];
    const share = next ? (at - point.at) / (next.at - point.at || 1) : 0;
    const [latitude, longitude] = point.drawn;
    const [toLatitude, toLongitude] = (next ?? point).drawn;
    return {
      latitude: latitude + share * (toLatitude - latitude),
      longitude: longitude + share * (toLongitude - longitude),
      point,
    };
  }
  return null;
}

/** Moves the playback clock, jumping over gaps so nobody waits through them. */
export function advance(track: Track, at: number, by: number): number {
  const target = Math.min(at + by, track.end);
  if (positionAt(track, target)) return target;
  const next = track.stretches.find(({ points }) => points[0].at >= target);
  return next ? next.points[0].at : track.end;
}
