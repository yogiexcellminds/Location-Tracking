import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { Component, input } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { vi } from 'vitest';
import { Auth } from '../core/auth';
import { TripRow } from '../core/models';
import { RouteMap } from '../shared/route-map';
import { RoutePlayback } from './route-playback';
import { TripDetails } from './trip-details';
import { Trips } from './trips';

/** The real map needs a canvas, which jsdom does not have. */
@Component({ selector: 'app-route-map', template: '' })
class NoMap {
  readonly track = input<unknown>();
  readonly position = input<unknown>();
  readonly showNotCounted = input<boolean>();
  readonly road = input<unknown>();
  readonly showRecorded = input<boolean>();
}

const settle = () => new Promise((resolve) => setTimeout(resolve));
const auth = {
  me: () => ({
    timezone: 'Asia/Kolkata',
    regions: [],
    engineers: [],
    event_labels: {},
    map: { tile_url: '', attribution: '' },
  }),
};
const ended: TripRow = {
  trip_id: 't1',
  name: '2026-12-25_07-10_Rahul',
  engineer_id: 'e1',
  engineer: 'Rahul',
  employee_code: 'E-1',
  region: null,
  device: 'Samsung SM-A546E',
  started_at: '2026-12-25T01:40:00Z',
  ended_at: '2026-12-25T03:10:00Z',
  status: 'ENDED',
  interval_seconds: 60,
  travel_mode: null,
  distance_m: 12340,
};
const active: TripRow = { ...ended, trip_id: 't2', ended_at: null, status: 'ACTIVE' };

describe('trips', () => {
  let server: HttpTestingController;

  beforeEach(() => {
    TestBed.configureTestingModule({
      providers: [
        provideHttpClient(),
        provideHttpClientTesting(),
        provideRouter([]),
        { provide: Auth, useValue: auth },
      ],
    });
    for (const page of [RoutePlayback, TripDetails])
      TestBed.overrideComponent(page, {
        remove: { imports: [RouteMap] },
        add: { imports: [NoMap] },
      });
    server = TestBed.inject(HttpTestingController);
  });

  it('lists trips with a link to each, and marks the one in progress', async () => {
    const fixture = TestBed.createComponent(Trips);
    fixture.detectChanges();
    server
      .expectOne((request) => request.url === '/api/v1/trips')
      .flush({ total: 2, items: [active, ended] });
    await settle();
    fixture.detectChanges();
    const rows = [...(fixture.nativeElement as HTMLElement).querySelectorAll('tbody tr')];
    expect(rows[0].textContent).toContain('In progress');
    expect(rows[1].querySelector('a')!.getAttribute('href')).toBe('/trips/t1');
    expect(rows[1].textContent).toContain('2026-12-25_07-10_Rahul');
    expect(rows[1].textContent).toContain('1 h 30 min');
    expect(rows[1].textContent).toContain('12.34');
  });

  describe('road matching', () => {
    const matching = {
      status: 'MATCHED',
      final: true,
      distance_m: 12000,
      matched_distance_m: 12000,
      matched_at: '2026-12-25T03:11:00Z',
      error: null,
    };
    const open = async (route: object) => {
      const fixture = TestBed.createComponent(TripDetails);
      fixture.componentRef.setInput('id', 't1');
      fixture.detectChanges();
      server
        .expectOne('/api/v1/trips/t1')
        .flush({ ...ended, travel_mode: 'DRIVING', points: [], photos: [] });
      await settle();
      fixture.detectChanges();
      server.expectOne('/api/v1/trips/t1/route').flush(route);
      await settle();
      fixture.detectChanges();
      return fixture.nativeElement as HTMLElement;
    };

    it('shows both distances, the reported one first', async () => {
      const page = await open({ lines: [[[18.5, 73.8]]], kinds: ['MATCHED'], matching });
      expect(page.querySelector('.total')!.textContent).toContain('12.34 km');
      expect(page.textContent).toContain('12.00 km');
      expect(page.textContent).toContain('Driving');
      expect(page.textContent).toContain('Show recorded points');
    });

    it('does not claim roads that were not found, and can try again', async () => {
      const page = await open({
        lines: [[[18.5, 73.8]]],
        kinds: ['GPS'],
        matching: { ...matching, status: 'FAILED', matched_distance_m: 0, error: 'timed out' },
      });
      expect(page.textContent).toContain('timed out');
      expect(page.textContent).not.toContain('Blue follows roads');
      const again = [...page.querySelectorAll('button')].find((b) => b.textContent === 'Try now');
      again!.click();
      expect(server.expectOne('/api/v1/trips/t1/match').request.method).toBe('POST');
    });
  });

  it('shows the photos of a trip as thumbnails, each opening in full', async () => {
    HTMLDialogElement.prototype.showModal ??= () => undefined;
    vi.stubGlobal('URL', Object.assign(URL, { createObjectURL: () => 'blob:photo' }));
    const fixture = TestBed.createComponent(TripDetails);
    const page: HTMLElement = fixture.nativeElement;
    fixture.componentRef.setInput('id', 't1');
    fixture.detectChanges();
    const photo = { width: 4, height: 3, uploaded_at: '2026-12-25T03:00:00Z' };
    const photos = [
      { ...photo, photo_id: 'p1' },
      { ...photo, photo_id: 'p2' },
    ];
    server.expectOne('/api/v1/trips/t1').flush({ ...ended, points: [], photos });
    await settle();
    fixture.detectChanges();
    // Requested with the user's sign-in, not by the browser as an open address.
    for (const id of ['p1', 'p2'])
      server.expectOne(`/api/v1/trips/t1/photos/${id}?small=true`).flush(new Blob(['x']));
    fixture.detectChanges();
    expect(page.querySelectorAll('app-trip-photos li img').length).toBe(2);
    page.querySelector<HTMLButtonElement>('[aria-label="Open photo 2"]')!.click();
    fixture.detectChanges();
    server.expectOne('/api/v1/trips/t1/photos/p2').flush(new Blob(['x']));
    fixture.detectChanges();
    expect(page.querySelector('dialog img')!.getAttribute('src')).toBe('blob:photo');
    expect(page.querySelector('dialog')!.textContent).toContain('2 of 2');
    vi.unstubAllGlobals();
  });

  it('explains a trip that cannot be opened', async () => {
    const fixture = TestBed.createComponent(TripDetails);
    fixture.componentRef.setInput('id', 't9');
    fixture.detectChanges();
    server
      .expectOne('/api/v1/trips/t9')
      .flush(
        { error: { code: 'TRIP_NOT_FOUND', message: 'Trip was not found.' } },
        { status: 404, statusText: 'Not Found' },
      );
    await settle();
    fixture.detectChanges();
    expect(fixture.nativeElement.textContent).toContain('Trip was not found.');
  });

  it('plays back one trip of a day with only its own points and alerts', async () => {
    const points = [
      ['t1', '01:40', 0],
      ['t1', '01:41', 500],
      ['t2', '05:00', 0],
      ['t2', '05:01', 700],
    ].map(([session_id, time, segment_distance_m]) => ({
      session_id,
      event_time: `2026-12-25T${time}:00Z`,
      latitude: 18.5,
      longitude: 73.8,
      accuracy_m: null,
      battery_percent: null,
      status: 'ACCEPTED',
      segment_distance_m,
    }));
    const alert = (session_id: string, alert_type: string) => ({
      session_id,
      alert_type,
      occurred_at: '2026-12-25T01:40:30Z',
    });
    const fixture = TestBed.createComponent(RoutePlayback);
    const page: HTMLElement = fixture.nativeElement;
    fixture.componentRef.setInput('engineer', 'e1');
    fixture.componentRef.setInput('day', '2026-12-25');
    fixture.detectChanges();
    server
      .expectOne((request) => request.url === '/api/v1/routes')
      .flush({ distance_m: 1200, trips: [ended, active], points });
    server
      .expectOne((request) => request.url === '/api/v1/alerts')
      .flush({ total: 2, items: [alert('t1', 'GPS_OFF'), alert('t2', 'REBOOTED')] });
    await settle();
    fixture.detectChanges();
    expect(page.querySelector('.total')!.textContent).toContain('1.20 km');
    expect(page.querySelector('.happenings')!.textContent).toContain('Tracking was off');

    fixture.componentRef.setInput('trip', 't1');
    fixture.detectChanges();
    expect(page.querySelector('.total')!.textContent).toContain('0.50 km');
    const happenings = page.querySelector('.happenings')!.textContent;
    expect(happenings).toContain('GPS_OFF');
    expect(happenings).not.toContain('REBOOTED');
    expect(happenings).not.toContain('Tracking was off');

    fixture.componentRef.setInput('trip', 'of another day');
    fixture.detectChanges();
    expect(page.querySelector('.total')!.textContent).toContain('1.20 km');
  });
});
