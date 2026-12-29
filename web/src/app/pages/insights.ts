import { Component, computed, inject, input, signal } from '@angular/core';
import { RouterLink, RouterLinkActive } from '@angular/router';
import { pagedResource } from '../core/api';
import { Format, addDays, duration, km } from '../core/format';
import { ActivityRow, Filters, Period } from '../core/models';
import { ExportButtons } from '../shared/export-buttons';
import { FilterBar } from '../shared/filter-bar';
import { LoadState } from '../shared/load-state';
import { Pager } from '../shared/pager';
import { Avatar } from '../shared/avatar';

const REPORTS = [
  { id: 'daily-activity', label: 'Each day' },
  { id: 'engineer-activity', label: 'Compare engineers' },
  { id: 'region-activity', label: 'Compare regions' },
];
const PERIODS: { id: Period; label: string }[] = [
  { id: 'day', label: 'Day' },
  { id: 'week', label: 'Week' },
  { id: 'month', label: 'Month' },
];

@Component({
  selector: 'app-insights',
  imports: [Avatar, ExportButtons, FilterBar, LoadState, Pager, RouterLink, RouterLinkActive],
  template: `
    <div class="page-head">
      <h1>Insights</h1>
      <app-export-buttons [report]="report()" [filters]="sent()" />
    </div>
    <nav aria-label="Insights" class="tabs">
      @for (item of reports; track item.id) {
        <a
          [routerLink]="['/insights', item.id]"
          routerLinkActive="active"
          ariaCurrentWhenActive="page"
          >{{ item.label }}</a
        >
      }
    </nav>
    <app-filter-bar [(filters)]="filters" [fields]="['dates', 'region', 'engineer']">
      @if (!daily()) {
        <label
          >Compare by
          <select (change)="period.set($any($event.target).value)">
            @for (item of periods; track item.id) {
              <option [value]="item.id" [selected]="item.id === period()">{{ item.label }}</option>
            }
          </select>
        </label>
      }
    </app-filter-bar>
    <p class="hint">
      These figures come from phone locations. They are indicators, not proof that a customer was
      visited. Halts shorter than the shortest stop count as travel.
      @if (!daily() && period() !== 'day') {
        Weeks start on Monday. Only the chosen dates are counted.
      }
    </p>
    <div class="table">
      <app-load-state [from]="list.rows" [empty]="!!page() && !page()!.items.length" />
      @if (page(); as page) {
        @if (page.items.length) {
          <table>
            <thead>
              <tr>
                <th>{{ daily() || period() === 'day' ? 'Date' : 'Period from' }}</th>
                @if (!byRegion()) {
                  <th>Engineer</th>
                }
                <th>Region</th>
                @if (daily()) {
                  <th>Start and end</th>
                } @else {
                  <th class="number">{{ byRegion() ? 'Engineers' : 'Days' }}</th>
                }
                <th class="number">Distance (km)</th>
                <th class="number">Travel</th>
                <th class="number">Stopped</th>
                <th class="number">Stops</th>
                <th class="number">Gaps</th>
                <th class="number">Coverage</th>
                <th>Highlights</th>
              </tr>
            </thead>
            <tbody>
              @for (row of page.items; track $index) {
                <tr>
                  <td class="nowrap">
                    @if (daily()) {
                      <a
                        routerLink="/routes"
                        [queryParams]="{ engineer: row.engineer_id, day: row.date }"
                        >{{ format.day(row.date) }}</a
                      >
                    } @else if (period() === 'month') {
                      {{ row.period.slice(0, 7) }}
                    } @else {
                      {{ format.day(row.period) }}
                    }
                  </td>
                  @if (!byRegion()) {
                    <td>
                      <app-avatar [name]="row.engineer" [code]="row.employee_code" />
                      {{ row.engineer }} <span class="sub">{{ row.employee_code }}</span>
                    </td>
                  }
                  <td>{{ row.region ?? 'No region' }}</td>
                  @if (daily()) {
                    <td class="nowrap">{{ clock(row.started_at) }} – {{ clock(row.ended_at) }}</td>
                  } @else {
                    <td class="number">
                      {{ byRegion() ? row.engineers : row.days }}
                      @if (byRegion()) {
                        <span class="sub">{{ row.days }} days in total</span>
                      }
                    </td>
                  }
                  <td class="number">{{ km(row.distance_m) }}</td>
                  <td class="number">{{ time(row.travel_seconds) }}</td>
                  <td class="number">{{ time(row.stopped_seconds) }}</td>
                  <td class="number">
                    {{ row.stop_count ?? '–' }}
                    @if (daily() && row.stop_count) {
                      <span class="sub">longest {{ time(row.longest_stop_seconds) }}</span>
                    }
                  </td>
                  <td class="number">
                    {{ row.gap_count ?? '–' }}
                    @if (row.gap_count) {
                      <span class="sub">{{ time(row.gap_seconds) }}</span>
                    }
                  </td>
                  <td class="number">
                    {{ row.success_rate === null ? '–' : row.success_rate.toFixed(0) + '%' }}
                  </td>
                  <td>
                    @for (mark of marks(row); track mark) {
                      <span class="badge warn">{{ mark }}</span>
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
  styles: `
    .hint {
      margin: 0 0 1rem;
      max-width: 48rem;
    }
    .badge {
      margin: 0 0.3rem 0.2rem 0;
    }
  `,
})
export class Insights {
  readonly report = input.required<string>();
  protected readonly format = inject(Format);
  protected readonly km = km;
  protected readonly reports = REPORTS;
  protected readonly periods = PERIODS;
  protected readonly daily = computed(() => this.report() === 'daily-activity');
  protected readonly byRegion = computed(() => this.report() === 'region-activity');

  private readonly today = this.format.today();
  protected readonly filters = signal<Filters>({
    from_date: addDays(this.today, -6),
    to_date: this.today,
  });
  protected readonly period = signal<Period>('week');
  protected readonly sent = computed<Filters>(() =>
    this.daily() ? this.filters() : { ...this.filters(), period: this.period() },
  );
  protected readonly list = pagedResource<ActivityRow>(() => `reports/${this.report()}`, this.sent);
  protected readonly page = computed(() =>
    this.list.rows.hasValue() ? this.list.rows.value() : undefined,
  );

  protected time(seconds: number | null): string {
    return seconds === null ? '–' : duration(seconds * 1000);
  }

  protected clock(at: string | null): string {
    return at ? this.format.time(at).slice(0, 5) : '–';
  }

  protected marks(row: ActivityRow): string[] {
    if (this.daily()) {
      return [
        row.long_stop && 'Long stop',
        row.repeated_route && 'Repeated route',
        row.low_coverage && 'Low coverage',
      ].filter((mark) => mark !== false);
    }
    const counted: [string, number][] = [
      ['Long stop', row.long_stop_days],
      ['Repeated route', row.repeated_route_days],
      ['Low coverage', row.low_coverage_days],
    ];
    return counted
      .filter(([, days]) => days > 0)
      .map(([mark, days]) => `${mark}: ${days} ${days === 1 ? 'day' : 'days'}`);
  }
}
