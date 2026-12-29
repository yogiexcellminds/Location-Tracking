import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { Component, input } from '@angular/core';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { vi } from 'vitest';
import { Auth } from '../core/auth';
import { ActivityRow, LiveRow } from '../core/models';
import { avatarColour, initialOf } from '../shared/avatar';
import { grouped } from '../shared/grouping';
import { LiveMap } from '../shared/live-map';
import { Insights } from './insights';
import { Live } from './live';

@Component({ selector: 'app-live-map', template: '' })
class NoMap {
  readonly rows = input<LiveRow[]>();
  readonly view = input<string>();
  readonly selected = input<string | null>();
}

const auth = {
  me: () => ({
    timezone: 'Asia/Kolkata',
    regions: [{ region_id: 'west', region_name: 'West' }],
    engineers: [],
    event_labels: {},
    map: { tile_url: '', attribution: '' },
  }),
};
const asha: LiveRow = {
  engineer_id: 'e1',
  engineer: 'Asha',
  employee_code: 'E-1',
  region: 'West',
  status: 'MOVING',
  live: true,
  connected: true,
  interval_seconds: 5,
  recorded_at: '2026-12-29T05:00:00Z',
  latitude: 18.5,
  longitude: 73.8,
  speed_mps: 10,
  battery_percent: 64,
  today_distance_m: 12340,
  photo_id: null,
  trip_id: 't1',
  trip_name: 'Visit to Mehta',
  trip_started_at: '2026-12-29T04:00:00Z',
};
const ravi: LiveRow = {
  ...asha,
  engineer_id: 'e2',
  engineer: 'Ravi',
  status: 'OFFLINE',
  live: false,
  connected: false,
  recorded_at: '2026-12-29T03:00:00Z',
};

describe('live map and insights', () => {
  let server: HttpTestingController;

  beforeEach(() => {
    vi.useFakeTimers({ now: Date.parse('2026-12-29T05:00:03Z') });
    TestBed.configureTestingModule({
      providers: [
        provideHttpClient(),
        provideHttpClientTesting(),
        provideRouter([]),
        { provide: Auth, useValue: auth },
      ],
    });
    TestBed.overrideComponent(Live, {
      remove: { imports: [LiveMap] },
      add: { imports: [NoMap] },
    });
    server = TestBed.inject(HttpTestingController);
  });
  afterEach(() => vi.useRealTimers());

  const asked = () => server.expectOne((request) => request.url === '/api/v1/live');
  const text = (fixture: ComponentFixture<unknown>) =>
    (fixture.nativeElement as HTMLElement).textContent!.replace(/\s+/g, ' ');
  const open = (items: LiveRow[]) => {
    const fixture = TestBed.createComponent(Live);
    fixture.detectChanges();
    asked().flush({ items });
    fixture.detectChanges();
    return fixture;
  };

  it('asks again by itself and shows the new position', () => {
    const fixture = open([asha]);
    expect(text(fixture)).toContain('Moving. Live, 10:30:00');
    vi.advanceTimersByTime(3000);
    asked().flush({ items: [{ ...asha, recorded_at: '2026-12-29T05:00:05Z' }] });
    fixture.detectChanges();
    expect(text(fixture)).toContain('Moving. Live, 10:30:05');
  });

  it('never calls an old position live', () => {
    const fixture = open([ravi]);
    expect(text(fixture)).toContain('Offline. Last seen 08:30:00');
    expect(text(fixture)).not.toContain('Live, ');
  });

  it('stops calling positions live when the server cannot be reached', () => {
    const fixture = open([asha]);
    for (let i = 0; i < 6; i++) {
      vi.advanceTimersByTime(3000);
      asked().error(new ProgressEvent('error'));
    }
    fixture.detectChanges();
    expect(text(fixture)).toContain('The server could not be reached');
    expect(text(fixture)).toContain('Offline. Last seen 10:30:00');
    expect(text(fixture)).not.toContain('Live, ');
  });

  it('shows details of the chosen engineer and a link to the route', () => {
    const fixture = open([asha, ravi]);
    const root = fixture.nativeElement as HTMLElement;
    root.querySelector<HTMLButtonElement>('.people button')!.click();
    fixture.detectChanges();
    const card = root.querySelector('.card')!;
    const details = card.textContent!.replace(/\s+/g, ' ');
    for (const part of ['Asha', 'Visit to Mehta', 'West', '36 km/h', '64%', '12.34 km'])
      expect(details).toContain(part);
    const links = [...card.querySelectorAll('a')].map((link) => link.getAttribute('href'));
    expect(links).toEqual(['/trips/t1', '/routes?engineer=e1&day=2026-12-29']);
  });

  it('filters by status here and by region on the server', () => {
    const fixture = open([asha, ravi]);
    const root = fixture.nativeElement as HTMLElement;
    const [region, , status] = root.querySelectorAll('select');
    status.value = 'OFFLINE';
    status.dispatchEvent(new Event('change'));
    fixture.detectChanges();
    const people = [...root.querySelectorAll('.people li')].map((item) => item.textContent);
    expect(people.length).toBe(1);
    expect(people[0]).toContain('Ravi');
    region.value = 'west';
    region.dispatchEvent(new Event('change'));
    fixture.detectChanges();
    expect(asked().request.params.get('region_id')).toBe('west');
  });

  it('asks only for people who are tracking, and says when there are none', () => {
    const fixture = TestBed.createComponent(Live);
    fixture.detectChanges();
    const request = asked();
    expect(request.request.params.get('tracking')).toBe('true');
    request.flush({ items: [] });
    fixture.detectChanges();
    expect(text(fixture)).toContain('Nobody is tracking now.');
  });

  it('finds people by name, code and trip', () => {
    const fixture = open([asha, { ...ravi, trip_name: 'Trip, 29 Dec 2026, 8:00 AM' }]);
    const root = fixture.nativeElement as HTMLElement;
    const search = root.querySelector<HTMLInputElement>('input[type=search]')!;
    const found = (words: string) => {
      search.value = words;
      search.dispatchEvent(new Event('input'));
      fixture.detectChanges();
      return [...root.querySelectorAll('.people button')].map((one) => one.textContent!.trim());
    };
    expect(found('mehta').length).toBe(1);
    expect(found('mehta')[0]).toContain('Asha');
    expect(found('RAVI west')[0]).toContain('Ravi');
    expect(found('nobody')).toEqual([]);
  });

  it('shows the picture, and the initial again once it is removed', () => {
    const local = vi.fn(() => 'blob:one');
    const revoke = vi.fn();
    vi.stubGlobal('URL', Object.assign(URL, { createObjectURL: local, revokeObjectURL: revoke }));
    const fixture = open([{ ...asha, photo_id: 'p1' }]);
    const face = () => (fixture.nativeElement as HTMLElement).querySelector('.people app-avatar')!;
    expect(face().textContent!.trim()).toBe('A');
    server
      .expectOne('/api/v1/engineers/e1/photo?small=true&v=p1')
      .flush(new Blob(['x'], { type: 'image/jpeg' }));
    fixture.detectChanges();
    expect(face().querySelector('img')!.getAttribute('src')).toBe('blob:one');
    vi.advanceTimersByTime(3000);
    asked().flush({ items: [asha] });
    fixture.detectChanges();
    expect(face().querySelector('img')).toBeNull();
    expect(face().textContent!.trim()).toBe('A');
    expect(revoke).toHaveBeenCalledWith('blob:one');
    vi.unstubAllGlobals();
  });

  it('groups markers that would cover each other', () => {
    const points = [0, 10, 100, 45].map((x) => ({ x, y: 0 }));
    const groups = grouped(points, (point) => point, 40).map((group) => group.map(({ x }) => x));
    expect(groups).toEqual([[0, 10], [100], [45]]);
  });

  it('gives the same colour as the app and one whole letter', () => {
    expect(avatarColour('SE-104')).toBe(avatarColour('SE-104'));
    expect([initialOf(' asha'), initialOf(''), initialOf('🙂x')]).toEqual(['A', '?', '🙂']);
  });

  it('stops asking when the page is left', () => {
    open([asha]).destroy();
    vi.advanceTimersByTime(10_000);
    server.expectNone((request) => request.url === '/api/v1/live');
  });

  it('labels insights as indicators and shows highlights', async () => {
    vi.useRealTimers();
    const fixture = TestBed.createComponent(Insights);
    fixture.componentRef.setInput('report', 'daily-activity');
    fixture.detectChanges();
    const row = {
      ...asha,
      date: '2026-12-28',
      distance_m: 5000,
      started_at: '2026-12-28T04:00:00Z',
      ended_at: null,
      travel_seconds: null,
      stopped_seconds: 5400,
      stop_count: 2,
      longest_stop_seconds: 3700,
      gap_count: 0,
      gap_seconds: 0,
      success_rate: 71.2,
      long_stop: true,
      repeated_route: false,
      low_coverage: true,
    } as unknown as ActivityRow;
    server
      .expectOne((request) => request.url === '/api/v1/reports/daily-activity')
      .flush({ total: 1, items: [row] });
    await new Promise((resolve) => setTimeout(resolve));
    fixture.detectChanges();
    expect(text(fixture)).toContain('not proof that a customer was visited');
    const badges = [...(fixture.nativeElement as HTMLElement).querySelectorAll('td .badge')];
    expect(badges.map((badge) => badge.textContent)).toEqual(['Long stop', 'Low coverage']);
    expect(text(fixture)).toContain('1 h 30 min');
  });
});
