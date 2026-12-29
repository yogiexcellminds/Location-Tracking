import { HttpClient } from '@angular/common/http';
import { Injectable, inject, signal } from '@angular/core';
import { AlertRow, Page } from './models';

/** How many alerts the user can see are open, for the badge in the navigation. */
@Injectable({ providedIn: 'root' })
export class OpenAlerts {
  readonly count = signal(0);
  private readonly http = inject(HttpClient);

  /** On failure the last known number stays; the pages themselves report connection problems. */
  refresh(): void {
    this.http
      .get<Page<AlertRow>>('/api/v1/alerts', { params: { status: 'OPEN', limit: 1 } })
      .subscribe({ next: ({ total }) => this.count.set(total), error: () => undefined });
  }
}
