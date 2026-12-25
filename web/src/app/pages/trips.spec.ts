import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { Auth } from '../core/auth';
import { TripRow } from '../core/models';
import { TripDetails } from './trip-details';
import { Trips } from './trips';

const settle = () => new Promise((resolve) => setTimeout(resolve));
const auth = {
  me: () => ({
    timezone: 'Asia/Kolkata',
    regions: [],
    engineers: [],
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
});
