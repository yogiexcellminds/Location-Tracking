import { HttpClient, provideHttpClient, withInterceptors } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { Router, provideRouter } from '@angular/router';
import { authInterceptor } from './auth.interceptor';

const settle = () => new Promise((resolve) => setTimeout(resolve));

describe('authInterceptor', () => {
  let http: HttpClient;
  let server: HttpTestingController;

  beforeEach(() => {
    sessionStorage.setItem('refresh_token', 'r1');
    TestBed.configureTestingModule({
      providers: [
        provideHttpClient(withInterceptors([authInterceptor])),
        provideHttpClientTesting(),
        provideRouter([]),
      ],
    });
    http = TestBed.inject(HttpClient);
    server = TestBed.inject(HttpTestingController);
  });

  afterEach(() => {
    server.verify();
    sessionStorage.clear();
  });

  it('renews an expired token once for requests that fail together', async () => {
    const answers: unknown[] = [];
    http.get('/api/v1/devices').subscribe((answer) => answers.push(answer));
    http.get('/api/v1/alerts').subscribe((answer) => answers.push(answer));
    server.expectOne('/api/v1/auth/refresh').flush({ access_token: 'old' });
    await settle();
    const unauthorised = { status: 401, statusText: 'Unauthorized' };
    server.expectOne('/api/v1/devices').flush(null, unauthorised);
    server.expectOne('/api/v1/alerts').flush(null, unauthorised);
    server.expectOne('/api/v1/auth/refresh').flush({ access_token: 'new' });
    await settle();
    for (const path of ['/api/v1/devices', '/api/v1/alerts']) {
      const retry = server.expectOne(path);
      expect(retry.request.headers.get('Authorization')).toBe('Bearer new');
      retry.flush('ok');
    }
    expect(answers).toEqual(['ok', 'ok']);
  });

  it('returns to the sign-in page when the session cannot be renewed', async () => {
    const navigate = vi.spyOn(TestBed.inject(Router), 'navigate').mockResolvedValue(true);
    http.get('/api/v1/devices').subscribe({ error: () => undefined });
    server
      .expectOne('/api/v1/auth/refresh')
      .flush(null, { status: 401, statusText: 'Unauthorized' });
    await settle();
    server
      .match('/api/v1/auth/refresh')
      .forEach((again) => again.flush(null, { status: 401, statusText: 'Unauthorized' }));
    await settle();
    expect(navigate).toHaveBeenCalledWith(['/sign-in'], { queryParams: { expired: true } });
    expect(sessionStorage.getItem('refresh_token')).toBeNull();
  });
});
