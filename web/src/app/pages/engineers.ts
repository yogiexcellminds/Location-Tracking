import { httpResource } from '@angular/common/http';
import { Component, DestroyRef, computed, inject, signal } from '@angular/core';
import { RouterLink } from '@angular/router';
import { toParams } from '../core/api';
import { Format, km } from '../core/format';
import { DeviceRow, Filters } from '../core/models';
import { ExportButtons } from '../shared/export-buttons';
import { FilterBar } from '../shared/filter-bar';
import { LoadState } from '../shared/load-state';
import { Avatar } from '../shared/avatar';

const REFRESH_MS = 60_000;
const STATUS = {
  TRACKING: { label: 'Tracking', tone: 'good' },
  SILENT: { label: 'No signal', tone: 'bad' },
  NOT_TRACKING: { label: 'Not tracking', tone: '' },
  NO_DEVICE: { label: 'No phone yet', tone: '' },
};

@Component({
  selector: 'app-engineers',
  imports: [Avatar, ExportButtons, FilterBar, LoadState, RouterLink],
  template: `
    <div class="page-head">
      <h1>Engineers</h1>
      <app-export-buttons report="devices" [filters]="filters()" />
    </div>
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
    </app-filter-bar>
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
              <th class="number">Battery</th>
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
                <td class="number">
                  {{ row.battery_percent === null ? '–' : row.battery_percent + '%' }}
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
})
export class Engineers {
  protected readonly format = inject(Format);
  protected readonly km = km;
  protected readonly look = STATUS;
  protected readonly filters = signal<Filters>({});
  protected readonly status = signal('');
  protected readonly devices = httpResource<{ items: DeviceRow[] }>(() => ({
    url: '/api/v1/devices',
    params: toParams(this.filters()),
  }));
  protected readonly all = computed(() =>
    this.devices.hasValue() ? this.devices.value().items : [],
  );
  protected readonly rows = computed(() =>
    this.all().filter((row) => !this.status() || row.status === this.status()),
  );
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
}
