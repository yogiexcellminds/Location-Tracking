import { HttpErrorResponse, httpResource } from '@angular/common/http';
import { Signal, linkedSignal } from '@angular/core';
import { Filters, Page } from './models';

export const PAGE_SIZE = 50;

export function toParams(filters: Filters): Record<string, string> {
  return Object.fromEntries(Object.entries(filters).filter(([, value]) => value));
}

/** A server-side page of rows that reloads when the path, filters or offset change. */
export function pagedResource<T>(path: () => string, filters: Signal<Filters>) {
  const offset = linkedSignal<unknown, number>({
    source: () => [path(), filters()],
    computation: () => 0,
  });
  const rows = httpResource<Page<T>>(() => ({
    url: `/api/v1/${path()}`,
    params: { ...toParams(filters()), limit: PAGE_SIZE, offset: offset() },
  }));
  return { offset, rows };
}

/** The server explains refusals in words meant for the user; everything else is a connection. */
export function errorMessage(error: unknown): string {
  // Resources wrap what HttpClient reports.
  const cause = error instanceof HttpErrorResponse ? error : (error as Error | undefined)?.cause;
  if (cause instanceof HttpErrorResponse && cause.error?.error?.message) {
    return cause.error.error.message;
  }
  return 'The server could not be reached. Check the connection and try again.';
}
