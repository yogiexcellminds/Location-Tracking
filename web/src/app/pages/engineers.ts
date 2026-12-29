import { httpResource } from '@angular/common/http';
import { Component, DestroyRef, computed, inject, signal } from '@angular/core';
import { RouterLink } from '@angular/router';
import { toParams } from '../core/api';
import { Auth } from '../core/auth';
import { Format, km } from '../core/format';
import { DeviceRow, Filters } from '../core/models';
import { ExportButtons } from '../shared/export-buttons';
import { FilterBar } from '../shared/filter-bar';
import { LoadState } from '../shared/load-state';
import { Avatar } from '../shared/avatar';
import { PageHeader } from '../shared/page-header';

const REFRESH_MS = 60_000;
const STATUS = {
  TRACKING: { label: 'Tracking', tone: 'good' },
  SILENT: { label: 'No signal', tone: 'bad' },
  NOT_TRACKING: { label: 'Not tracking', tone: '' },
  NO_DEVICE: { label: 'No phone yet', tone: '' },
};

@Component({
  selector: 'app-engineers',
  imports: [Avatar, ExportButtons, FilterBar, LoadState, PageHeader, RouterLink],
  template: `
    <app-page-header heading="Engineers" about="Who is tracking now, and the state of their phones">
      <app-export-buttons report="devices" [filters]="filters()" />
      @if (admin) {
        <a class="button" routerLink="/admin/users" [queryParams]="{ add: true }">Add engineer</a>
      }
    </app-page-header>
    <app-filter-bar [(filters)]="filters" [fields]="['region', 'engineer']">
      <label
        >Status
        <select (change)="status.set($any($event.target).value)">
          <option value="">Any status ({{ all().length }})</option>
          @for (option of statuses(); track option.id) {
            <option [value]="option.id" [selected]="option.id === status()">
              {{ option.label }} ({{ option.count }})
            </option>
          }
        </select>
      </label>
      <label
        >Battery
        <select (change)="battery.set($any($event.target).value)">
          <option value="">Any level</option>
          @for (option of levels; track option.id) {
            <option [value]="option.id" [selected]="option.id === battery()">
              {{ option.label }}
            </option>
          }
        </select>
      </label>
      <button type="button" class="clear" (click)="clear()">Clear filters</button>
    </app-filter-bar>
    @if (devices.hasValue()) {
      <dl class="stats">
        <div>
          <dt>Total engineers</dt>
          <dd>{{ totals().engineers }}</dd>
        </div>
        <div>
          <dt><i class="moving"></i>Tracking now</dt>
          <dd>{{ totals().tracking }}</dd>
        </div>
        <div>
          <dt><i class="old"></i>Open alerts</dt>
          <dd>{{ totals().alerts }}</dd>
        </div>
      </dl>
    }
    <div class="table">
      <app-load-state [from]="devices" [empty]="devices.hasValue() && !rows().length" />
      @if (rows().length) {
        <table>
          <thead>
            <tr>
              <th>Engineer</th>
              <th>Status</th>
              <th class="number">Today (km)</th>
              <th class="number">Open alerts</th>
              <th>Battery</th>
              <th>Last sync</th>
              <th>Phone</th>
              <th>Android</th>
              <th>App</th>
            </tr>
          </thead>
          <tbody>
            @for (row of rows(); track row.engineer_id + row.device_id) {
              <tr>
                <td>
                  <app-avatar [name]="row.engineer" [code]="row.employee_code" />
                  <a
                    routerLink="/routes"
                    [queryParams]="{ engineer: row.engineer_id, day: format.today() }"
                    >{{ row.engineer }}</a
                  >
                  <span class="sub">{{ row.employee_code }}, {{ row.region ?? 'no region' }}</span>
                </td>
                <td>
                  <span class="badge" [class]="look[row.status].tone">{{
                    look[row.status].label
                  }}</span>
                  @if (row.status === 'SILENT') {
                    <span class="sub">since {{ format.dateTime(row.last_seen_at) }}</span>
                  }
                </td>
                <td class="number">{{ row.device_id ? km(row.today_distance_m) : '–' }}</td>
                <td class="number">
                  @if (row.open_alerts) {
                    <a routerLink="/alerts" [queryParams]="{ engineer: row.engineer_id }">{{
                      row.open_alerts
                    }}</a>
                  } @else {
                    0
                  }
                </td>
                <td>
                  @if (row.battery_percent === null) {
                    –
                  } @else {
                    <span class="battery" [class]="level(row.battery_percent)">
                      <span class="meter" aria-hidden="true"
                        ><span [style.width.%]="row.battery_percent"></span
                      ></span>
                      {{ row.battery_percent }}%
                    </span>
                  }
                </td>
                <td class="nowrap">
                  {{ format.dateTime(row.last_sync_at) }}
                  @if (row.pending_records) {
                    <span class="sub">{{ row.pending_records }} records waiting</span>
                  }
                </td>
                <td>{{ row.model ? row.manufacturer + ' ' + row.model : '–' }}</td>
                <td>{{ row.android_version ?? '–' }}</td>
                <td>{{ row.app_version ?? '–' }}</td>
              </tr>
            }
          </tbody>
        </table>
      }
    </div>
  `,
  styles: `
    .battery {
      display: flex;
      align-items: center;
      gap: 0.6rem;
      font-variant-numeric: tabular-nums;
    }
    .meter {
      width: 3.5rem;
    }
    .full .meter span {
      background: var(--good-dot);
    }
    .half .meter span {
      background: #f59e0b;
    }
    .low .meter span {
      background: var(--bad-dot);
    }
  `,
})
export class Engineers {
  protected readonly format = inject(Format);
  protected readonly km = km;
  protected readonly look = STATUS;
  protected readonly filters = signal<Filters>({});
  protected readonly status = signal('');
  protected readonly battery = signal('');
  protected readonly levels = [
    { id: 'full', label: '50% or more' },
    { id: 'half', label: '20 to 49%' },
    { id: 'low', label: 'Below 20%' },
  ];
  protected readonly admin = inject(Auth).me().role === 'ADMIN';
  protected readonly devices = httpResource<{ items: DeviceRow[] }>(() => ({
    url: '/api/v1/devices',
    params: toParams(this.filters()),
  }));
  protected readonly all = computed(() =>
    this.devices.hasValue() ? this.devices.value().items : [],
  );
  protected readonly rows = computed(() =>
    this.all().filter(
      (row) =>
        (!this.status() || row.status === this.status()) &&
        (!this.battery() ||
          (row.battery_percent !== null && this.level(row.battery_percent) === this.battery())),
    ),
  );
  /** Someone with two phones has two rows, each with all of their alerts. */
  protected readonly totals = computed(() => {
    const people = new Map(this.all().map((row) => [row.engineer_id, row.open_alerts]));
    const tracking = this.all().filter((row) => row.status === 'TRACKING');
    return {
      engineers: people.size,
      tracking: new Set(tracking.map((row) => row.engineer_id)).size,
      alerts: [...people.values()].reduce((sum, alerts) => sum + alerts, 0),
    };
  });
  protected readonly statuses = computed(() =>
    Object.entries(STATUS).map(([id, { label }]) => ({
      id,
      label,
      count: this.all().filter((row) => row.status === id).length,
    })),
  );

  constructor() {
    const timer = setInterval(() => this.devices.reload(), REFRESH_MS);
    inject(DestroyRef).onDestroy(() => clearInterval(timer));
  }

  protected level(percent: number): string {
    return percent >= 50 ? 'full' : percent >= 20 ? 'half' : 'low';
  }

  protected clear(): void {
    this.filters.set({});
    this.status.set('');
    this.battery.set('');
  }
}
