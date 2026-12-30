import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { Auth } from '../../core/auth';
import { TrackingPolicy, UserRow } from '../../core/models';
import { Phones } from './phones';
import { Tracking } from './tracking';
import { Users } from './users';

const settle = () => new Promise((resolve) => setTimeout(resolve));
const auth = {
  me: () => ({ username: 'boss', role: 'ADMIN', timezone: 'Asia/Kolkata' }),
  reload: vi.fn(),
};

describe('administration', () => {
  let server: HttpTestingController;

  beforeEach(() => {
    // jsdom does not open dialogs.
    HTMLDialogElement.prototype.showModal ??= function (this: HTMLDialogElement) {
      this.open = true;
    };
    TestBed.configureTestingModule({
      providers: [
        provideHttpClient(),
        provideHttpClientTesting(),
        { provide: Auth, useValue: auth },
      ],
    });
    server = TestBed.inject(HttpTestingController);
  });

  function button(page: HTMLElement, text: string): HTMLButtonElement {
    const found = [...page.querySelectorAll('button')].find((b) => b.textContent?.trim() === text);
    if (!found) throw new Error(`No button ${text}`);
    return found;
  }

  function submit(page: HTMLElement): void {
    page.querySelector('form')!.dispatchEvent(new Event('submit', { cancelable: true }));
  }

  it('sends only what a manager form holds, and no empty password', async () => {
    const mira: UserRow = {
      user_id: 'u1',
      username: 'mira',
      display_name: 'Mira Rao',
      role: 'MANAGER',
      status: 'ACTIVE',
      employee_code: null,
      engineer_type: null,
      region_id: null,
      region_ids: ['west'],
    };
    const region = { region_code: 'X', parent_region_id: null };
    const fixture = TestBed.createComponent(Users);
    const page: HTMLElement = fixture.nativeElement;
    fixture.detectChanges();
    server.expectOne('/api/v1/admin/users').flush({ items: [mira] });
    server.expectOne('/api/v1/admin/regions').flush({
      items: [
        { ...region, region_id: 'west', region_name: 'West' },
        { ...region, region_id: 'south', region_name: 'South' },
      ],
    });
    await fixture.whenStable();
    button(page, 'Edit').click();
    await fixture.whenStable();
    page.querySelector<HTMLInputElement>('input[value=south]')!.checked = true;
    submit(page);
    const request = server.expectOne('/api/v1/admin/users/u1');
    expect(request.request.method).toBe('PATCH');
    expect(request.request.body).toEqual({
      display_name: 'Mira Rao',
      status: 'ACTIVE',
      region_ids: ['west', 'south'],
    });
    request.flush(
      { error: { message: 'Refused for a reason.' } },
      { status: 422, statusText: 'Unprocessable' },
    );
    await settle();
    await fixture.whenStable();
    expect(page.querySelector('dialog .error')?.textContent).toBe('Refused for a reason.');
  });

  it('deactivates a phone only after confirmation, warning about waiting records', async () => {
    const fixture = TestBed.createComponent(Phones);
    const page: HTMLElement = fixture.nativeElement;
    fixture.detectChanges();
    const phone = {
      device_id: 'd1',
      engineer: 'Asha',
      employee_code: 'E-1',
      manufacturer: 'Samsung',
      model: 'A54',
      registered_at: '2026-12-01T00:00:00Z',
      last_seen_at: null,
      pending_records: 12,
      status: 'ACTIVE',
    };
    server.expectOne('/api/v1/admin/devices').flush({ items: [phone] });
    await fixture.whenStable();
    button(page, 'Deactivate').click();
    await fixture.whenStable();
    server.expectNone('/api/v1/admin/devices/d1');
    expect(page.querySelector('dialog')?.textContent).toContain('12 records');
    button(page, 'Deactivate phone').click();
    const request = server.expectOne('/api/v1/admin/devices/d1');
    expect(request.request.body).toEqual({ status: 'REVOKED' });
    request.flush({});
    await settle();
    fixture.detectChanges();
    expect(page.querySelector('dialog')).toBeNull();
    server.expectOne('/api/v1/admin/devices').flush({ items: [{ ...phone, status: 'REVOKED' }] });
    await fixture.whenStable();
    expect(button(page, 'Reactivate')).toBeTruthy();
  });

  it('converts units and leaves untouched settings exactly as they were', async () => {
    const policy: TrackingPolicy = {
      interval_seconds: 60,
      max_accuracy_m: 50,
      stationary_radius_m: 25,
      max_speed_mps: 33.337,
      gap_threshold_seconds: 900,
      foot_interval_seconds: 10,
      walking_max_speed_mps: 11 / 3.6,
      running_max_speed_mps: 25 / 3.6,
      foot_gap_threshold_seconds: 90,
      heartbeat_timeout_seconds: 1201,
      max_future_skew_seconds: 300,
      stop_radius_m: 100,
      stop_seconds: 600,
      long_stop_seconds: 3600,
      low_coverage_percent: 80,
      repeated_route_percent: 80,
    };
    const fixture = TestBed.createComponent(Tracking);
    const page: HTMLElement = fixture.nativeElement;
    fixture.detectChanges();
    server.expectOne('/api/v1/admin/tracking-policy').flush(policy);
    await fixture.whenStable();
    const gap = page.querySelector<HTMLInputElement>('[name=gap_threshold_seconds]')!;
    expect(gap.value).toBe('15');
    gap.value = '1';
    submit(page);
    server.expectNone('/api/v1/admin/tracking-policy');
    gap.value = '20';
    page.querySelector<HTMLSelectElement>('[name=interval_seconds]')!.value = '5';
    page.querySelector<HTMLSelectElement>('[name=foot_interval_seconds]')!.value = '5';
    const silence = page.querySelector<HTMLInputElement>('[name=foot_gap_threshold_seconds]')!;
    expect(silence.value).toBe('90');
    silence.value = '120';
    submit(page);
    const request = server.expectOne('/api/v1/admin/tracking-policy');
    expect(request.request.body).toEqual({
      ...policy,
      interval_seconds: 5,
      foot_interval_seconds: 5,
      foot_gap_threshold_seconds: 120,
      gap_threshold_seconds: 1200,
    });
  });
});
