import { Component, computed, inject, signal } from '@angular/core';
import { pagedResource } from '../core/api';
import { Auth } from '../core/auth';
import { Format, addDays } from '../core/format';
import { Filters, LogRow } from '../core/models';
import { ExportButtons } from '../shared/export-buttons';
import { FilterBar } from '../shared/filter-bar';
import { LoadState } from '../shared/load-state';
import { Pager } from '../shared/pager';
import { Avatar } from '../shared/avatar';

@Component({
  selector: 'app-logs',
  imports: [Avatar, ExportButtons, FilterBar, LoadState, Pager],
  template: `
    <div class="page-head">
      <h1>Logs</h1>
      <app-export-buttons report="logs" [filters]="filters()" />
    </div>
    <app-filter-bar [(filters)]="filters" [fields]="['dates', 'region', 'engineer']">
      <label
        >Type
        <select (change)="set({ kind: $any($event.target).value, code: '' })">
          <option value="">Activity and app errors</option>
          <option value="ACTIVITY">User and phone activity</option>
          <option value="APPLICATION">App errors</option>
        </select>
      </label>
      @if (filters().kind !== 'APPLICATION') {
        <label
          >Event
          <select (change)="set({ code: $any($event.target).value })">
            <option value="">All events</option>
            @for (code of events(); track code) {
              <option [value]="code" [selected]="code === filters().code">
                {{ format.event(code) }}
              </option>
            }
          </select>
        </label>
      }
    </app-filter-bar>
    <div class="table">
      <app-load-state [from]="list.rows" [empty]="!!page() && !page()!.items.length" />
      @if (page(); as page) {
        @if (page.items.length) {
          <table>
            <thead>
              <tr>
                <th>Occurred</th>
                <th>Received</th>
                <th>Engineer</th>
                <th>Event</th>
                <th>Details</th>
                <th>Phone</th>
              </tr>
            </thead>
            <tbody>
              @for (row of page.items; track row.log_id) {
                <tr>
                  <td class="nowrap">{{ format.dateTime(row.occurred_at) }}</td>
                  <td class="nowrap">{{ format.dateTime(row.received_at) }}</td>
                  <td>
                    <app-avatar [name]="row.engineer" [code]="row.employee_code" />
                    {{ row.engineer }} <span class="sub">{{ row.employee_code }}</span>
                  </td>
                  <td>
                    {{ format.event(row.code) }}
                    @if (row.source === 'INFERRED') {
                      <span class="sub">inferred</span>
                    }
                  </td>
                  <td class="details">
                    @if (row.severity) {
                      <span
                        class="badge"
                        [class]="
                          row.severity === 'INFO' ? '' : row.severity === 'WARNING' ? 'warn' : 'bad'
                        "
                        >{{ row.severity }}</span
                      >
                    }
                    {{ row.message }}
                    @for (item of details(row); track item[0]) {
                      <span class="sub">{{ item[0] }}: {{ item[1] }}</span>
                    }
                  </td>
                  <td>{{ row.device }}</td>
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
  styles: `
    .details {
      max-width: 32rem;
      overflow-wrap: anywhere;
    }
  `,
})
export class Logs {
  protected readonly format = inject(Format);
  private readonly me = inject(Auth).me;
  protected readonly events = computed(() => Object.keys(this.me().event_labels));
  protected readonly filters = signal<Filters>({
    from_date: addDays(this.format.today(), -6),
    to_date: this.format.today(),
  });
  protected readonly list = pagedResource<LogRow>(() => 'logs', this.filters);
  protected readonly page = computed(() =>
    this.list.rows.hasValue() ? this.list.rows.value() : undefined,
  );

  protected set(change: Filters): void {
    this.filters.update((filters) => ({ ...filters, ...change }));
  }

  protected details(row: LogRow): [string, string][] {
    return Object.entries(row.details).map(([key, value]) => [
      key,
      typeof value === 'string' ? value : JSON.stringify(value),
    ]);
  }
}
