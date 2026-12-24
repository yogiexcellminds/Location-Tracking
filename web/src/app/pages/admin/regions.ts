import { HttpClient, httpResource } from '@angular/common/http';
import { Component, computed, inject, signal } from '@angular/core';
import { Auth } from '../../core/auth';
import { RegionRow } from '../../core/models';
import { Saving } from '../../core/saving';
import { Dialog } from '../../shared/dialog';
import { LoadState } from '../../shared/load-state';

const URL = '/api/v1/admin/regions';

@Component({
  selector: 'app-admin-regions',
  imports: [Dialog, LoadState],
  template: `
    <div class="page-head">
      <h1>Regions</h1>
      <button type="button" class="primary" [disabled]="!regions.hasValue()" (click)="open(null)">
        Add region
      </button>
    </div>
    @if (done()) {
      <p class="done" role="status">{{ done() }}</p>
    }
    <div class="table">
      <app-load-state
        [from]="regions"
        [empty]="regions.hasValue() && !all().length"
        emptyText="No regions yet. Managers see engineers by region, so add one first."
      />
      @if (all().length) {
        <table>
          <thead>
            <tr>
              <th>Region</th>
              <th>Code</th>
              <th>Part of</th>
              <th><span class="hidden">Actions</span></th>
            </tr>
          </thead>
          <tbody>
            @for (row of all(); track row.region_id) {
              <tr>
                <td>{{ row.region_name }}</td>
                <td>{{ row.region_code }}</td>
                <td>{{ name(row.parent_region_id) }}</td>
                <td class="number">
                  <button
                    type="button"
                    [attr.aria-label]="'Edit ' + row.region_name"
                    (click)="open(row)"
                  >
                    Edit
                  </button>
                </td>
              </tr>
            }
          </tbody>
        </table>
      }
    </div>

    @if (editing(); as edit) {
      <app-dialog
        [heading]="edit.region ? edit.region.region_name : 'Add region'"
        (closed)="editing.set(null)"
      >
        <form class="form" (submit)="save($event, edit.region)">
          <label
            >Name
            <input
              name="region_name"
              required
              maxlength="200"
              autocomplete="off"
              [value]="edit.region?.region_name ?? ''"
            />
          </label>
          <label
            >Code
            <input
              name="region_code"
              required
              maxlength="200"
              autocomplete="off"
              [value]="edit.region?.region_code ?? ''"
            />
          </label>
          <label
            >Part of
            <select name="parent_region_id">
              <option value="">No other region</option>
              @for (region of all(); track region.region_id) {
                @if (region.region_id !== edit.region?.region_id) {
                  <option
                    [value]="region.region_id"
                    [selected]="region.region_id === edit.region?.parent_region_id"
                  >
                    {{ region.region_name }}
                  </option>
                }
              }
            </select>
            <span class="hint"
              >Managers of the region above also see the engineers of this one.</span
            >
          </label>
          @if (saving.error()) {
            <p class="error" role="alert">{{ saving.error() }}</p>
          }
          <div class="actions">
            <button type="button" (click)="editing.set(null)">Cancel</button>
            <button class="primary" [disabled]="saving.busy()">
              {{ saving.busy() ? 'Saving…' : 'Save' }}
            </button>
          </div>
        </form>
      </app-dialog>
    }
  `,
})
export class Regions {
  protected readonly regions = httpResource<{ items: RegionRow[] }>(() => URL);
  protected readonly all = computed(() =>
    this.regions.hasValue() ? this.regions.value().items : [],
  );
  protected readonly editing = signal<{ region: RegionRow | null } | null>(null);
  protected readonly done = signal('');
  protected saving = new Saving();
  private readonly auth = inject(Auth);
  private readonly http = inject(HttpClient);

  protected name(id: string | null): string {
    return this.all().find((region) => region.region_id === id)?.region_name ?? '–';
  }

  protected open(region: RegionRow | null): void {
    this.saving = new Saving();
    this.done.set('');
    this.editing.set({ region });
  }

  protected async save(event: Event, region: RegionRow | null): Promise<void> {
    event.preventDefault();
    const form = new FormData(event.target as HTMLFormElement);
    const body = {
      region_name: form.get('region_name'),
      region_code: form.get('region_code'),
      parent_region_id: form.get('parent_region_id') || null,
    };
    const request = region
      ? this.http.put(`${URL}/${region.region_id}`, body)
      : this.http.post(URL, body);
    if (await this.saving.run(request)) {
      this.editing.set(null);
      this.done.set(`${body.region_name} was saved.`);
      this.regions.reload();
      this.auth.reload();
    }
  }
}
