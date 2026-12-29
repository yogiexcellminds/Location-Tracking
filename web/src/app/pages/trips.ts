import { Component, computed, inject, signal } from '@angular/core';
import { RouterLink } from '@angular/router';
import { pagedResource } from '../core/api';
import { Format, km, tripDuration } from '../core/format';
import { Filters, TripRow } from '../core/models';
import { FilterBar } from '../shared/filter-bar';
import { LoadState } from '../shared/load-state';
import { Pager } from '../shared/pager';
import { Avatar } from '../shared/avatar';
import { PageHeader } from '../shared/page-header';

@Component({
  selector: 'app-trips',
  imports: [Avatar, FilterBar, LoadState, PageHeader, Pager, RouterLink],
  template: `
    <app-page-header heading="Trips" about="Every Start and Stop of tracking"> </app-page-header>
    <app-filter-bar [(filters)]="filters" [fields]="['dates', 'region', 'engineer']" />
    <div class="table">
      <app-load-state [from]="list.rows" [empty]="!!page() && !page()!.items.length" />
      @if (page(); as page) {
        @if (page.items.length) {
          <table>
            <thead>
              <tr>
                <th>Trip</th>
                <th>Engineer</th>
                <th>Started</th>
                <th>Ended</th>
                <th>Duration</th>
                <th class="number">Distance (km)</th>
                <th>Phone</th>
              </tr>
            </thead>
            <tbody>
              @for (row of page.items; track row.trip_id) {
                <tr>
                  <td class="nowrap">
                    <a [routerLink]="['/trips', row.trip_id]">{{ row.name }}</a>
                  </td>
                  <td>
                    <app-avatar [name]="row.engineer" [code]="row.employee_code" />
                    {{ row.engineer }}
                    <span class="sub"
                      >{{ row.employee_code }}, {{ row.region ?? 'no region' }}</span
                    >
                  </td>
                  <td class="nowrap">{{ format.dateTime(row.started_at) }}</td>
                  <td class="nowrap">
                    @if (row.status === 'ACTIVE') {
                      <span class="badge good">In progress</span>
                    } @else {
                      {{ format.dateTime(row.ended_at) }}
                    }
                  </td>
                  <td class="nowrap">{{ tripDuration(row) }}</td>
                  <td class="number">{{ km(row.distance_m) }}</td>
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
})
export class Trips {
  protected readonly format = inject(Format);
  protected readonly km = km;
  protected readonly tripDuration = tripDuration;
  protected readonly filters = signal<Filters>({});
  protected readonly list = pagedResource<TripRow>(() => 'trips', this.filters);
  protected readonly page = computed(() =>
    this.list.rows.hasValue() ? this.list.rows.value() : undefined,
  );
}
