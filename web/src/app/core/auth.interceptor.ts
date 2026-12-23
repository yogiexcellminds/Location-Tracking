import { HttpErrorResponse, HttpInterceptorFn, HttpRequest } from '@angular/common/http';
import { inject } from '@angular/core';
import { catchError, from, switchMap, throwError } from 'rxjs';
import { Auth } from './auth';

function rejected(error: unknown): boolean {
  return error instanceof HttpErrorResponse && error.status === 401;
}

/** Adds the access token and, when it has expired, renews it once and repeats the request. */
export const authInterceptor: HttpInterceptorFn = (request, next) => {
  if (request.url.includes('/auth/')) return next(request);
  const auth = inject(Auth);
  const withToken = (token: string): HttpRequest<unknown> =>
    request.clone({ setHeaders: { Authorization: `Bearer ${token}` } });
  return from(auth.token()).pipe(
    switchMap((token) => next(withToken(token))),
    catchError((error) =>
      rejected(error)
        ? from(auth.refresh()).pipe(switchMap((token) => next(withToken(token))))
        : throwError(() => error),
    ),
    catchError((error) => {
      if (rejected(error)) void auth.expired();
      return throwError(() => error);
    }),
  );
};
