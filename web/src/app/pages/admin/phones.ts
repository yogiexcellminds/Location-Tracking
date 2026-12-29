import { HttpClient, httpResource } from '@angular/common/http';
import { Component, computed, inject, signal } from '@angular/core';
import { Format } from '../../core/format';
import { PhoneRow } from '../../core/models';
import { Saving } from '../../core/saving';
import { Dialog } from '../../shared/dialog';
import { LoadState } from '../../shared/load-state';
import { Avatar } from '../../shared/avatar';

const URL = '/api/v1/admin/devices';

@Component({
  selector: 'app-admin-phones',
  imports: [Avatar, Dialog, LoadState],
  template: `
    <div class="page-head"><h1>Phones</h1></div>
    <div class="filters">
      <label
        >Search
        <input
          type="search"
          placeholder="Engineer, employee code or phone"
          (input)="search.set($any($event.target).value)"
        />
      </label>
      <label
        >Status
        <select (change)="status.set($any($event.target).value)">
          <option value="">Active and deactivated</option>
          <option value="ACTIVE">Active</option>
          <option value="REVOKED">Deactivated</option>
        </select>
      </label>
    </div>
    @if (done()) {
      <p class="done" role="status">{{ done() }}</p>
    }
    <div class="table">
      <app-load-state
        [from]="phones"
        [empty]="phones.hasValue() && !rows().length"
        [emptyText]="
          all().length
            ? 'Nothing matches these filters.'
            : 'No phones yet. A phone is added when an engineer first signs in to the app.'
        "
      />
      @if (rows().length) {
        <table>
          <thead>
            <tr>
              <th>Engineer</th>
              <th>Phone</th>
              <th>Android</th>
              <th>App</th>
              <th>Added</th>
              <th>Last contact</th>
              <th>Status</th>
              <th><span class="hidden">Actions</span></th>
            </tr>
          </thead>
          <tbody>
            @for (row of rows(); track row.device_id) {
              <tr>
                <td>
                  <app-avatar [name]="row.engineer" [code]="row.employee_code" />
                  {{ row.engineer }}
                  <span class="sub">{{ row.employee_code }}</span>
                </td>
                <td>{{ row.manufacturer }} {{ row.model }}</td>
                <td>{{ row.android_version }}</td>
                <td>{{ row.app_version }}</td>
                <td class="nowrap">{{ format.day(format.dayOf(row.registered_at)) }}</td>
                <td class="nowrap">
                  {{ format.dateTime(row.last_seen_at) }}
                  @if (row.pending_records) {
                    <span class="sub">{{ row.pending_records }} records waiting</span>
                  }
                </td>
                <td>
                  <span class="badge" [class]="row.status === 'ACTIVE' ? 'good' : 'bad'">{{
                    row.status === 'ACTIVE' ? 'Active' : 'Deactivated'
                  }}</span>
                </td>
                <td class="number">
                  <button
                    type="button"
                    [attr.aria-label]="
                      (row.status === 'ACTIVE' ? 'Deactivate ' : 'Reactivate ') +
                      row.model +
                      ' of ' +
                      row.engineer
                    "
                    (click)="open(row)"
                  >
                    {{ row.status === 'ACTIVE' ? 'Deactivate' : 'Reactivate' }}
                  </button>
                </td>
              </tr>
            }
          </tbody>
        </table>
      }
    </div>

    @if (chosen(); as phone) {
      <app-dialog
        [heading]="phone.status === 'ACTIVE' ? 'Deactivate this phone?' : 'Reactivate this phone?'"
        (closed)="chosen.set(null)"
      >
        <div class="form">
          <p>{{ phone.manufacturer }} {{ phone.model }}, used by {{ phone.engineer }}.</p>
          @if (phone.status === 'ACTIVE') {
            <ul>
              <li>The server will refuse everything this phone sends.</li>
              <li>
                {{ phone.engineer }} is signed out on every phone and browser, and has to sign in
                again on a replacement.
              </li>
              <li>Trips already received are kept. Nothing is erased from the phone.</li>
            </ul>
            @if (phone.pending_records) {
              <p class="error">
                At last contact, {{ phone.pending_records }} records were still waiting on this
                phone. They can be uploaded only if it is reactivated.
              </p>
            }
          } @else {
            <p>
              {{ phone.engineer }} can sign in on this phone again. Records still stored on it are
              then uploaded.
            </p>
          }
          @if (saving.error()) {
            <p class="error" role="alert">{{ saving.error() }}</p>
          }
          <div class="actions">
            <button type="button" (click)="chosen.set(null)">Cancel</button>
            <button
              type="button"
              class="primary"
              [disabled]="saving.busy()"
              (click)="change(phone)"
            >
              {{ phone.status === 'ACTIVE' ? 'Deactivate phone' : 'Reactivate phone' }}
            </button>
          </div>
        </div>
      </app-dialog>
    }
  `,
})
export class Phones {
  protected readonly format = inject(Format);
  protected readonly search = signal('');
  protected readonly status = signal('');
  protected readonly phones = httpResource<{ items: PhoneRow[] }>(() => URL);
  protected readonly all = computed(() =>
    this.phones.hasValue() ? this.phones.value().items : [],
  );
  protected readonly rows = computed(() => {
    const text = this.search().trim().toLowerCase();
    return this.all().filter(
      (row) =>
        (!this.status() || row.status === this.status()) &&
        `${row.engineer} ${row.employee_code} ${row.manufacturer} ${row.model}`
          .toLowerCase()
          .includes(text),
    );
  });
  protected readonly chosen = signal<PhoneRow | null>(null);
  protected readonly done = signal('');
  protected saving = new Saving();
  private readonly http = inject(HttpClient);

  protected open(phone: PhoneRow): void {
    this.saving = new Saving();
    this.done.set('');
    this.chosen.set(phone);
  }

  protected async change(phone: PhoneRow): Promise<void> {
    const status = phone.status === 'ACTIVE' ? 'REVOKED' : 'ACTIVE';
    if (await this.saving.run(this.http.patch(`${URL}/${phone.device_id}`, { status }))) {
      this.chosen.set(null);
      this.done.set(
        `${phone.model} of ${phone.engineer} was ${status === 'ACTIVE' ? 'reactivated' : 'deactivated'}.`,
      );
      this.phones.reload();
    }
  }
}
