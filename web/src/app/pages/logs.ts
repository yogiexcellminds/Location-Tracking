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
import { PageHeader } from '../shared/page-header';

@Component({
  selector: 'app-logs',
  imports: [Avatar, ExportButtons, FilterBar, LoadState, PageHeader, Pager],
  template: `
    <app-page-header heading="Logs" about="What happened on the phones and in the app">
      <app-export-buttons report="logs" [filters]="filters()" />
    </app-page-header>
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
                    @if (row.kind === 'APPLICATION' && trace(row); as trace) {
                      <details>
                        <summary>
                          <code
                            >{{
                              trace
                                .split(
                                  '
'
                                )[0]
                                .slice(0, 90)
                            }}…</code
                          >
                          <span class="more">Show full trace</span>
                          <span class="less">Hide</span>
                        </summary>
                        <pre>{{ trace }}</pre>
                      </details>
                    } @else {
                      {{ row.message }}
                      @for (item of details(row); track item[0]) {
                        <span class="sub">{{ item[0] }}: {{ item[1] }}</span>
                      }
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
      min-width: 20rem;
      max-width: 32rem;
      overflow-wrap: anywhere;
    }
    details {
      margin-top: 0.4rem;
      padding: 0.5rem 0.75rem;
      background: #fff1f2;
      border: 1px solid #fecdd3;
      border-radius: var(--radius-small);
    }
    summary {
      cursor: pointer;
    }
    code,
    pre {
      font-size: 0.8rem;
    }
    pre {
      max-height: 18rem;
      margin: 0.5rem 0 0;
      overflow: auto;
      white-space: pre-wrap;
    }
    .more,
    .less {
      display: block;
      font-size: 0.8rem;
      color: var(--accent);
    }
    details[open] code,
    details[open] .more,
    details:not([open]) .less {
      display: none;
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

  /** The whole text of an app error, if it is too long to read inside the table. */
  protected trace(row: LogRow): string | null {
    const more = this.details(row).map(([key, value]) => `${key}: ${value}`);
    const text = [row.message, ...more].filter(Boolean).join('\n');
    return text.length > 90 || text.includes('\n') ? text : null;
  }

  protected details(row: LogRow): [string, string][] {
    return Object.entries(row.details).map(([key, value]) => [
      key,
      typeof value === 'string' ? value : JSON.stringify(value),
    ]);
  }
}
