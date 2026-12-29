import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { Router, provideRouter } from '@angular/router';
import { Auth } from '../core/auth';
import { Pager } from '../shared/pager';
import { Shell } from '../shell';
import { Engineers } from './engineers';
import { Logs } from './logs';
import { Reports } from './reports';
import { SignIn } from './sign-in';

const me = {
  display_name: 'Mira',
  username: 'mira',
  role: 'ADMIN',
  timezone: 'Asia/Kolkata',
  regions: [{ region_id: 'west', region_name: 'West' }],
  engineers: [],
  event_labels: {},
};
const person = { engineer_id: 'e1', engineer: 'Asha', employee_code: 'E-1', region: 'West' };

describe('redesigned pages', () => {
  let server: HttpTestingController;

  function setUp(role = 'ADMIN'): void {
    TestBed.configureTestingModule({
      providers: [
        provideHttpClient(),
        provideHttpClientTesting(),
        provideRouter([]),
        { provide: Auth, useValue: { me: () => ({ ...me, role }) } },
      ],
    });
    server = TestBed.inject(HttpTestingController);
  }
  async function settle(fixture: ComponentFixture<unknown>): Promise<HTMLElement> {
    await new Promise((resolve) => setTimeout(resolve));
    fixture.detectChanges();
    return fixture.nativeElement;
  }
  const answer = (url: string, body: object) =>
    server.expectOne((request) => request.url === url).flush(body);
  const words = (element: Element | null) => element!.textContent!.replace(/\s+/g, ' ').trim();

  it('has all nine sections in the sidebar, with the number of open alerts', async () => {
    setUp();
    const fixture = TestBed.createComponent(Shell);
    fixture.detectChanges();
    const request = server.expectOne((one) => one.url === '/api/v1/alerts');
    expect(request.request.params.get('status')).toBe('OPEN');
    request.flush({ total: 4, items: [] });
    const page = await settle(fixture);
    const links = [...page.querySelectorAll('nav a')];
    expect(links.map((link) => link.getAttribute('href'))).toEqual([
      '/live',
      '/engineers',
      '/trips',
      '/routes',
      '/insights',
      '/reports',
      '/alerts',
      '/logs',
      '/admin',
    ]);
    expect(words(links[6])).toBe('Alerts 4 open');
    fixture.destroy();
  });

  it('opens the menu as a drawer and closes it after navigating', async () => {
    setUp('MANAGER');
    const fixture = TestBed.createComponent(Shell);
    fixture.detectChanges();
    const page: HTMLElement = fixture.nativeElement;
    expect(page.querySelectorAll('nav a').length).toBe(8);
    page.querySelector<HTMLButtonElement>('[aria-label=Menu]')!.click();
    fixture.detectChanges();
    expect(page.querySelector('.sidebar')!.classList).toContain('open');
    await TestBed.inject(Router).navigateByUrl('/');
    fixture.detectChanges();
    expect(page.querySelector('.sidebar')!.classList).not.toContain('open');
    fixture.destroy();
  });

  it('counts people once and colours the battery', async () => {
    setUp();
    const fixture = TestBed.createComponent(Engineers);
    fixture.detectChanges();
    const row = { ...person, status: 'TRACKING', open_alerts: 3, today_distance_m: 0 };
    const devices = {
      items: [
        { ...row, device_id: 'd1', battery_percent: 50 },
        { ...row, device_id: 'd2', battery_percent: 20, status: 'NOT_TRACKING' },
        { ...row, engineer_id: 'e2', device_id: 'd3', battery_percent: 19, open_alerts: 1 },
      ],
    };
    answer('/api/v1/devices', devices);
    const page = await settle(fixture);
    expect([...page.querySelectorAll('.stats dd')].map(words)).toEqual(['2', '2', '4']);
    const levels = [...page.querySelectorAll('.battery')].map((one) => one.classList[1]);
    expect(levels).toEqual(['full', 'half', 'low']);
    const battery = page.querySelectorAll('select')[3];
    battery.value = 'low';
    battery.dispatchEvent(new Event('change'));
    fixture.detectChanges();
    expect(page.querySelectorAll('tbody tr').length).toBe(1);
    page.querySelector<HTMLButtonElement>('.clear')!.click();
    fixture.detectChanges();
    answer('/api/v1/devices', devices);
    await settle(fixture);
    expect(page.querySelectorAll('tbody tr').length).toBe(3);
    expect(battery.value).toBe('');
    fixture.destroy();
  });

  it('draws no distance bars when every distance is zero', async () => {
    setUp();
    const fixture = TestBed.createComponent(Reports);
    fixture.componentRef.setInput('report', 'daily-distance');
    fixture.detectChanges();
    answer('/api/v1/reports/daily-distance', {
      total: 1,
      total_distance_m: 0,
      max_distance_m: 0,
      items: [{ ...person, date: '2026-12-29', distance_m: 0 }],
    });
    const page = await settle(fixture);
    expect(page.querySelector<HTMLElement>('.meter span')!.style.width).toBe('0%');
  });

  it('folds long app errors, and keeps short messages as they are', async () => {
    setUp();
    const fixture = TestBed.createComponent(Logs);
    fixture.detectChanges();
    const log = { ...person, kind: 'APPLICATION', code: 'FLUTTER_ERROR', severity: 'ERROR' };
    const long = 'StateError at ' + 'package:app/main.dart '.repeat(8);
    answer('/api/v1/logs', {
      total: 2,
      items: [
        { ...log, log_id: '1', message: long, details: {} },
        { ...log, log_id: '2', message: 'Short', details: {} },
      ],
    });
    const page = await settle(fixture);
    const cells = page.querySelectorAll('td.details');
    expect(cells[0].querySelector('details pre')!.textContent).toBe(long);
    expect(cells[1].querySelector('details')).toBeNull();
    expect(words(cells[1])).toBe('ERROR Short');
  });

  it('goes to any page of a long list', () => {
    setUp();
    const fixture = TestBed.createComponent(Pager);
    fixture.componentRef.setInput('total', 501);
    fixture.componentRef.setInput('offset', 0);
    fixture.detectChanges();
    const page: HTMLElement = fixture.nativeElement;
    expect(words(page)).toBe('Showing 1 to 50 of 501Previous 1 2 … 11 Next');
    page.querySelector<HTMLButtonElement>('[aria-label="Page 11"]')!.click();
    fixture.detectChanges();
    expect(fixture.componentInstance.offset()).toBe(500);
    expect(words(page)).toBe('Showing 501 to 501 of 501Previous 1 … 10 11 Next');
  });
});

describe('sign-in', () => {
  function open() {
    sessionStorage.clear();
    localStorage.clear();
    TestBed.configureTestingModule({
      providers: [provideHttpClient(), provideHttpClientTesting(), provideRouter([])],
    });
    const fixture = TestBed.createComponent(SignIn);
    fixture.detectChanges();
    return { fixture, page: fixture.nativeElement as HTMLElement };
  }

  it('shows and hides the password', () => {
    const { fixture, page } = open();
    const field = page.querySelector<HTMLInputElement>('#password')!;
    expect(field.type).toBe('password');
    page.querySelector<HTMLButtonElement>('[aria-label="Show password"]')!.click();
    fixture.detectChanges();
    expect(field.type).toBe('text');
  });

  for (const keep of [false, true]) {
    it(`${keep ? 'stays' : 'does not stay'} signed in after the browser is closed`, async () => {
      const { page } = open();
      const server = TestBed.inject(HttpTestingController);
      page.querySelector<HTMLInputElement>('#username')!.value = 'mira';
      page.querySelector<HTMLInputElement>('#password')!.value = 'secret';
      page.querySelector<HTMLInputElement>('[name=keep]')!.checked = keep;
      page.querySelector('form')!.dispatchEvent(new Event('submit', { cancelable: true }));
      server.expectOne('/api/v1/auth/token').flush({ access_token: 'a', refresh_token: 'r' });
      await new Promise((resolve) => setTimeout(resolve));
      server.expectOne('/api/v1/me').flush(me);
      expect(localStorage.getItem('refresh_token')).toBe(keep ? 'r' : null);
      expect(sessionStorage.getItem('refresh_token')).toBe(keep ? null : 'r');
      localStorage.clear();
      sessionStorage.clear();
    });
  }
});
