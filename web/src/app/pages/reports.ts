import { Component, computed, inject, input, signal } from '@angular/core';
import { RouterLink } from '@angular/router';
import { pagedResource } from '../core/api';
import { Format, addDays, km } from '../core/format';
import { Filters, ReportRow } from '../core/models';
import { ExportButtons } from '../shared/export-buttons';
import { FilterBar } from '../shared/filter-bar';
import { LoadState } from '../shared/load-state';
import { Pager } from '../shared/pager';
import { Avatar } from '../shared/avatar';
import { PageHeader } from '../shared/page-header';
import { SubTabs } from '../shared/sub-tabs';

const REPORTS = [
  { id: 'daily-distance', label: 'Daily distance' },
  { id: 'monthly-engineer-distance', label: 'Monthly by engineer' },
  { id: 'monthly-region-distance', label: 'Monthly by region' },
  { id: 'tracking-health', label: 'Tracking health' },
];

@Component({
  selector: 'app-reports',
  imports: [Avatar, ExportButtons, FilterBar, LoadState, PageHeader, Pager, RouterLink, SubTabs],
  template: `
    <app-page-header heading="Reports" about="Distances travelled, and how well tracking worked">
      <app-export-buttons [report]="report()" [filters]="sent()" />
    </app-page-header>
    <app-sub-tabs label="Reports" base="/reports" [tabs]="reports" />
    <app-filter-bar
      [(filters)]="filters"
      [fields]="monthly() ? ['month', 'region', 'engineer'] : ['dates', 'region', 'engineer']"
    />
    @if (health()) {
      <p class="info">
        Success rate is the share of expected location intervals that delivered a usable point.
        Battery used is the whole phone's consumption while tracking, not this app's alone.
      </p>
    }
    <div class="table">
      <app-load-state [from]="list.rows" [empty]="!!page() && !page()!.items.length" />
      @if (page(); as page) {
        @if (page.items.length) {
          <table>
            <thead>
              <tr>
                @if (!monthly()) {
                  <th>Date</th>
                }
                @if (!byRegion()) {
                  <th>Engineer</th>
                }
                <th>Region</th>
                @if (health()) {
                  <th>Phone</th>
                  <th class="number">Success rate</th>
                  <th class="number">Battery used</th>
                  <th class="number">Points used</th>
                  <th class="number">Points not used</th>
                } @else {
                  @if (monthly()) {
                    <th class="number">{{ byRegion() ? 'Engineers' : 'Days with tracking' }}</th>
                  }
                  <th class="number">Distance (km)</th>
                  <th class="bar-column" aria-hidden="true"></th>
                }
              </tr>
            </thead>
            <tbody>
              @for (row of page.items; track $index) {
                <tr>
                  @if (!monthly()) {
                    <td class="nowrap">
                      <a
                        routerLink="/routes"
                        [queryParams]="{ engineer: row.engineer_id, day: row.date }"
                        >{{ format.day(row.date) }}</a
                      >
                    </td>
                  }
                  @if (!byRegion()) {
                    <td>
                      <app-avatar [name]="row.engineer" [code]="row.employee_code" />
                      {{ row.engineer }} <span class="sub">{{ row.employee_code }}</span>
                    </td>
                  }
                  <td>{{ row.region ?? 'No region' }}</td>
                  @if (health()) {
                    <td>{{ row.device }}</td>
                    <td class="number">
                      {{ row.success_rate === null ? '–' : row.success_rate.toFixed(1) + '%' }}
                    </td>
                    <td class="number">
                      {{ row.battery_used_percent === null ? '–' : row.battery_used_percent + '%' }}
                    </td>
                    <td class="number">{{ row.valid_points }}</td>
                    <td class="number">{{ row.rejected_points }}</td>
                  } @else {
                    @if (monthly()) {
                      <td class="number">{{ byRegion() ? row.engineers : row.days }}</td>
                    }
                    <td class="number">{{ km(row.distance_m) }}</td>
                    <td class="bar-column" aria-hidden="true">
                      <span class="meter"
                        ><span [style.width.%]="share(row.distance_m)"></span
                      ></span>
                    </td>
                  }
                </tr>
              }
            </tbody>
            @if (!health()) {
              <tfoot>
                <tr>
                  <td [attr.colspan]="3">Total</td>
                  <td class="number">{{ km(page.total_distance_m ?? 0) }}</td>
                  <td></td>
                </tr>
              </tfoot>
            }
          </table>
        }
      }
    </div>
    @if (page(); as page) {
      <app-pager [total]="page.total" [(offset)]="list.offset" />
    }
  `,
  styles: `
    .bar-column {
      width: 40%;
      min-width: 8rem;
      vertical-align: middle;
    }
    .meter {
      height: 0.7rem;
    }
  `,
})
export class Reports {
  readonly report = input.required<string>();
  protected readonly format = inject(Format);
  protected readonly km = km;
  protected readonly reports = REPORTS;
  protected readonly monthly = computed(() => this.report().startsWith('monthly'));
  protected readonly byRegion = computed(() => this.report() === 'monthly-region-distance');
  protected readonly health = computed(() => this.report() === 'tracking-health');

  private readonly today = this.format.today();
  /** Kept while switching between reports, so the same engineer or period stays selected. */
  protected readonly filters = signal<Filters>({
    from_date: addDays(this.today, -6),
    to_date: this.today,
    month: this.today.slice(0, 7),
  });
  protected readonly sent = computed<Filters>(() => {
    const { month, from_date, to_date, ...rest } = this.filters();
    return this.monthly() ? { month, ...rest } : { from_date, to_date, ...rest };
  });
  protected readonly list = pagedResource<ReportRow>(() => `reports/${this.report()}`, this.sent);
  protected readonly page = computed(() =>
    this.list.rows.hasValue() ? this.list.rows.value() : undefined,
  );

  protected share(distance: number): number {
    return (100 * distance) / (this.page()?.max_distance_m || 1);
  }
}
