import { RoutePoint } from './models';
import { advance, buildTrack, positionAt } from './track';

const NINE = Date.parse('2026-12-20T03:30:00Z');
const MINUTE = 60_000;

function point(minute: number, extra: Partial<RoutePoint> = {}): RoutePoint {
  return {
    session_id: 'a',
    event_time: new Date(NINE + minute * MINUTE).toISOString(),
    latitude: minute,
    longitude: 70,
    accuracy_m: 8,
    speed_mps: null,
    battery_percent: null,
    status: 'ACCEPTED',
    reason: null,
    segment_distance_m: 0,
    gap_before: false,
    ...extra,
  };
}

const at = (minute: number) => NINE + minute * MINUTE;

describe('track', () => {
  const track = buildTrack([
    point(0),
    point(1, { status: 'REJECTED', reason: 'MOCK_LOCATION', latitude: 50 }),
    point(2),
    point(30, { gap_before: true }),
    point(31),
    point(60, { session_id: 'b' }),
    point(61, { session_id: 'b' }),
  ])!;

  it('breaks the route at gaps and between sessions', () => {
    expect(track.stretches.map(({ points }) => points.length)).toEqual([2, 2, 2]);
    expect(track.gaps.map(({ stopped }) => stopped)).toEqual([false, true]);
  });

  it('keeps rejected points apart and never moves the marker to them', () => {
    expect(track.notCounted).toHaveLength(1);
    expect(positionAt(track, at(1))?.latitude).toBeCloseTo(1);
  });

  it('interpolates between points and knows nothing inside a gap', () => {
    expect(positionAt(track, at(0.5))?.latitude).toBeCloseTo(0.5);
    expect(positionAt(track, at(2))?.latitude).toBe(2);
    expect(positionAt(track, at(15))).toBeNull();
  });

  it('draws and plays back a walk along its smooth line', () => {
    const walk = buildTrack([point(0, { line: [5, 71] }), point(2, { line: [7, 71] })])!;
    expect(walk.stretches[0].points.map(({ drawn }) => drawn)).toEqual([
      [5, 71],
      [7, 71],
    ]);
    expect(positionAt(walk, at(1))).toMatchObject({ latitude: 6, longitude: 71 });
    expect(walk.stretches[0].points[0].latitude, 'the recorded place').toBe(0);
  });

  it('jumps over gaps and stops at the end', () => {
    expect(advance(track, at(1.5), MINUTE)).toBe(at(30));
    expect(advance(track, at(31), 5 * MINUTE)).toBe(at(60));
    expect(advance(track, at(60.5), 5 * MINUTE)).toBe(at(61));
  });

  it('handles days without usable points', () => {
    expect(buildTrack([])).toBeNull();
    const poor = buildTrack([point(0, { status: 'LOW_CONFIDENCE' })])!;
    expect(poor.stretches).toEqual([]);
    expect(positionAt(poor, poor.start)).toBeNull();
    expect(advance(poor, poor.start, MINUTE)).toBe(poor.end);
  });
});
