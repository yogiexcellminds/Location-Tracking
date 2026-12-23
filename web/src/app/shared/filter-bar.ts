import { Component, computed, inject, input, model } from '@angular/core';
import { Auth } from '../core/auth';
import { Format } from '../core/format';
import { Filters } from '../core/models';

type Field = 'engineer' | 'region' | 'dates' | 'month';

/** The filters every table shares. A page puts its own extra filters inside the element. */
@Component({
  selector: 'app-filter-bar',
  template: `
    @if (shows().has('dates')) {
      <label
        >From
        <input
          type="date"
          [value]="filters().from_date ?? ''"
          [max]="filters().to_date ?? today"
          (change)="set({ from_date: value($event) })"
        />
      </label>
      <label
        >To
        <input
          type="date"
          [value]="filters().to_date ?? ''"
          [min]="filters().from_date ?? ''"
          [max]="today"
          (change)="set({ to_date: value($event) })"
        />
      </label>
    }
    @if (shows().has('month')) {
      <label
        >Month
        <input
          type="month"
          [value]="filters().month ?? ''"
          [max]="today.slice(0, 7)"
          (change)="set({ month: value($event) })"
        />
      </label>
    }
    @if (shows().has('region')) {
      <label
        >Region
        <select (change)="set({ region_id: value($event) })">
          <option value="">All regions</option>
          @for (region of me().regions; track region.region_id) {
            <option
              [value]="region.region_id"
              [selected]="region.region_id === filters().region_id"
            >
              {{ region.region_name }}
            </option>
          }
        </select>
      </label>
    }
    @if (shows().has('engineer')) {
      <label
        >Engineer
        <select (change)="set({ engineer_id: value($event) })">
          <option value="">All engineers</option>
          @for (person of me().engineers; track person.engineer_id) {
            <option
              [value]="person.engineer_id"
              [selected]="person.engineer_id === filters().engineer_id"
            >
              {{ person.display_name }} ({{ person.employee_code }})
            </option>
          }
        </select>
      </label>
    }
    <ng-content />
  `,
  host: { class: 'filters' },
})
export class FilterBar {
  readonly filters = model.required<Filters>();
  readonly fields = input.required<Field[]>();
  protected readonly me = inject(Auth).me;
  protected readonly today = inject(Format).today();
  protected readonly shows = computed(() => new Set(this.fields()));

  protected value(event: Event): string | undefined {
    return (event.target as HTMLInputElement | HTMLSelectElement).value || undefined;
  }

  protected set(change: Filters): void {
    this.filters.update((filters) => ({ ...filters, ...change }));
  }
}
