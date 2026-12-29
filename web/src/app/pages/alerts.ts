import { HttpClient } from '@angular/common/http';
import { Component, computed, inject, input, linkedSignal, signal } from '@angular/core';
import { RouterLink } from '@angular/router';
import { firstValueFrom } from 'rxjs';
import { errorMessage, pagedResource } from '../core/api';
import { Auth } from '../core/auth';
import { Format } from '../core/format';
import { AlertRow, Filters } from '../core/models';
import { OpenAlerts } from '../core/open-alerts';
import { ExportButtons } from '../shared/export-buttons';
import { FilterBar } from '../shared/filter-bar';
import { LoadState } from '../shared/load-state';
import { Pager } from '../shared/pager';
import { Avatar } from '../shared/avatar';
import { PageHeader } from '../shared/page-header';

@Component({
  selector: 'app-alerts',
  imports: [Avatar, ExportButtons, FilterBar, LoadState, PageHeader, Pager, RouterLink],
  template: `
    <app-page-header heading="Alerts" about="What may have interrupted tracking">
      <app-export-buttons report="alerts" [filters]="filters()" />
    </app-page-header>
    <app-filter-bar [(filters)]="filters" [fields]="['dates', 'region', 'engineer']">
      <label
        >Status
        <select (change)="set({ status: $any($event.target).value })">
          <option value="OPEN">Open</option>
          <option value="ACKNOWLEDGED">Acknowledged</option>
          <option value="">Open and acknowledged</option>
        </select>
      </label>
      <label
        >Alert
        <select (change)="set({ code: $any($event.target).value })">
          <option value="">All alerts</option>
          @for (type of me().alert_types; track type) {
            <option [value]="type">{{ format.event(type) }}</option>
          }
        </select>
      </label>
    </app-filter-bar>
    @if (error()) {
      <p class="error" role="alert">{{ error() }}</p>
    }
    <div class="table">
      <app-load-state [from]="list.rows" [empty]="!!page() && !page()!.items.length" />
      @if (page(); as page) {
        @if (page.items.length) {
          <table>
            <thead>
              <tr>
                <th>Occurred</th>
                <th>Engineer</th>
                <th>Alert</th>
                <th>Severity</th>
                <th>How we know</th>
                <th>Phone</th>
                <th>Status</th>
              </tr>
            </thead>
            <tbody>
              @for (row of page.items; track row.alert_id) {
                <tr>
                  <td class="nowrap">
                    <a
                      routerLink="/routes"
                      [queryParams]="{
                        engineer: row.engineer_id,
                        day: format.dayOf(row.occurred_at),
                      }"
                      >{{ format.dateTime(row.occurred_at) }}</a
                    >
                    @if (row.delayed) {
                      <span class="sub">received {{ format.dateTime(row.received_at) }}</span>
                    }
                  </td>
                  <td>
                    <app-avatar [name]="row.engineer" [code]="row.employee_code" />
                    {{ row.engineer }}
                    <span class="sub"
                      >{{ row.employee_code }}, {{ row.region ?? 'no region' }}</span
                    >
                  </td>
                  <td>{{ format.event(row.alert_type) }}</td>
                  <td>
                    <span class="badge" [class]="row.severity === 'HIGH' ? 'bad' : 'warn'">{{
                      row.severity === 'HIGH' ? 'High' : 'Medium'
                    }}</span>
                  </td>
                  <td>
                    @if (row.source_type === 'INFERRED') {
                      Inferred <span class="sub">the phone did not report this itself</span>
                    } @else {
                      Reported by phone
                    }
                  </td>
                  <td>{{ row.device }}</td>
                  <td>
                    @if (row.status === 'OPEN') {
                      <button
                        type="button"
                        [disabled]="saving().has(row.alert_id)"
                        [attr.aria-label]="
                          'Acknowledge ' + format.event(row.alert_type) + ', ' + row.engineer
                        "
                        (click)="acknowledge(row)"
                      >
                        Acknowledge
                      </button>
                    } @else {
                      Acknowledged
                      <span class="sub"
                        >{{ row.acknowledged_by }}, {{ format.dateTime(row.acknowledged_at) }}</span
                      >
                    }
                  </td>
                </tr>
              }
            </tbody>
          </table>
        }
      }
    </div>
    @if (page(); as page) {
      <app-pager [total]="page.total" [(offset)]="list.offset" />
    }
  `,
})
export class Alerts {
  /** Set by the link from the engineers table. */
  readonly engineer = input<string>();
  protected readonly format = inject(Format);
  protected readonly me = inject(Auth).me;
  protected readonly filters = linkedSignal<Filters>(() => ({
    status: 'OPEN',
    engineer_id: this.engineer(),
  }));
  protected readonly list = pagedResource<AlertRow>(() => 'alerts', this.filters);
  protected readonly page = computed(() =>
    this.list.rows.hasValue() ? this.list.rows.value() : undefined,
  );
  protected readonly saving = signal<ReadonlySet<string>>(new Set());
  protected readonly error = signal('');
  private readonly http = inject(HttpClient);
  private readonly open = inject(OpenAlerts);

  protected set(change: Filters): void {
    this.filters.update((filters) => ({ ...filters, ...change }));
  }

  protected async acknowledge(alert: AlertRow): Promise<void> {
    this.saving.update((ids) => new Set(ids).add(alert.alert_id));
    this.error.set('');
    try {
      const change = await firstValueFrom(
        this.http.patch<Partial<AlertRow>>(`/api/v1/alerts/${alert.alert_id}`, {
          status: 'ACKNOWLEDGED',
        }),
      );
      this.open.refresh();
      // The row stays in place, showing who acknowledged it, until the list is next loaded.
      this.list.rows.update(
        (page) =>
          page && {
            ...page,
            items: page.items.map((row) =>
              row.alert_id === alert.alert_id ? { ...row, ...change } : row,
            ),
          },
      );
    } catch (error) {
      this.error.set(errorMessage(error));
    } finally {
      this.saving.update((ids) => new Set([...ids].filter((id) => id !== alert.alert_id)));
    }
  }
}
