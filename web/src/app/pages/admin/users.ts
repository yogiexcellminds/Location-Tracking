import { HttpClient, httpResource } from '@angular/common/http';
import { Component, computed, effect, inject, input, signal, untracked } from '@angular/core';
import { Router } from '@angular/router';
import { Auth } from '../../core/auth';
import { RegionRow, UserRow } from '../../core/models';
import { Saving } from '../../core/saving';
import { Dialog } from '../../shared/dialog';
import { LoadState } from '../../shared/load-state';
import { Avatar } from '../../shared/avatar';

const URL = '/api/v1/admin/users';
const ROLES = { ENGINEER: 'Engineer', MANAGER: 'Manager', ADMIN: 'Administrator' };
type Role = keyof typeof ROLES;

@Component({
  selector: 'app-admin-users',
  imports: [Avatar, Dialog, LoadState],
  template: `
    <div class="page-head">
      <h1>Users</h1>
      <button type="button" class="primary" [disabled]="!regions.hasValue()" (click)="open(null)">
        Add user
      </button>
    </div>
    <div class="filters">
      <label
        >Search
        <input
          type="search"
          placeholder="Name, username or employee code"
          (input)="search.set($any($event.target).value)"
        />
      </label>
      <label
        >Role
        <select (change)="role.set($any($event.target).value)">
          <option value="">All roles</option>
          @for (option of roles; track option.code) {
            <option [value]="option.code">{{ option.label }}</option>
          }
        </select>
      </label>
      <label
        >Status
        <select (change)="status.set($any($event.target).value)">
          <option value="ACTIVE">Active</option>
          <option value="DISABLED">Disabled</option>
          <option value="">Active and disabled</option>
        </select>
      </label>
    </div>
    @if (done()) {
      <p class="done" role="status">{{ done() }}</p>
    }
    <div class="table">
      <app-load-state [from]="users" [empty]="users.hasValue() && !rows().length" />
      @if (regions.error()) {
        <app-load-state [from]="regions" />
      }
      @if (rows().length) {
        <table>
          <thead>
            <tr>
              <th>Name</th>
              <th>Role</th>
              <th>Region</th>
              <th>Status</th>
              <th><span class="hidden">Actions</span></th>
            </tr>
          </thead>
          <tbody>
            @for (row of rows(); track row.user_id) {
              <tr>
                <td>
                  @if (row.employee_code; as code) {
                    <app-avatar [name]="row.display_name" [code]="code" />
                  }
                  {{ row.display_name }}
                  <span class="sub"
                    >{{ row.username }}{{ row.employee_code ? ', ' + row.employee_code : '' }}</span
                  >
                </td>
                <td>
                  {{ row.role ? label[row.role] : '–' }}
                  @if (row.engineer_type) {
                    <span class="sub">{{
                      row.engineer_type === 'SALES' ? 'Sales' : 'Service'
                    }}</span>
                  }
                </td>
                <td>{{ where(row) }}</td>
                <td>
                  <span class="badge" [class.good]="row.status === 'ACTIVE'">{{
                    row.status === 'ACTIVE' ? 'Active' : 'Disabled'
                  }}</span>
                </td>
                <td class="number">
                  <button
                    type="button"
                    [disabled]="!regions.hasValue()"
                    [attr.aria-label]="'Edit ' + row.display_name"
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
        [heading]="edit.user ? edit.user.display_name : 'Add user'"
        (closed)="editing.set(null)"
      >
        <form class="form" (submit)="save($event, edit.user)">
          @if (edit.user) {
            <p class="hint">
              {{ edit.user.role ? label[edit.user.role] : 'No role' }}, username
              {{ edit.user.username }}. The role and username cannot be changed.
            </p>
          } @else {
            <label
              >Role
              <select name="role" (change)="newRole.set($any($event.target).value)">
                @for (option of roles; track option.code) {
                  <option [value]="option.code">{{ option.label }}</option>
                }
              </select>
            </label>
            <label
              >Username
              <input
                name="username"
                required
                maxlength="200"
                autocomplete="off"
                autocapitalize="none"
              />
              <span class="hint">Cannot be changed later.</span>
            </label>
          }
          <label
            >Full name
            <input
              name="display_name"
              required
              maxlength="200"
              autocomplete="off"
              [value]="edit.user?.display_name ?? ''"
            />
          </label>
          @if (formRole() === 'ENGINEER') {
            <label
              >Employee code
              <input
                name="employee_code"
                required
                maxlength="200"
                autocomplete="off"
                [value]="edit.user?.employee_code ?? ''"
              />
            </label>
            <label
              >Type
              <select name="engineer_type">
                <option value="SERVICE">Service</option>
                <option value="SALES" [selected]="edit.user?.engineer_type === 'SALES'">
                  Sales
                </option>
              </select>
            </label>
            <label
              >Region
              <select name="region_id">
                <option value="">No region</option>
                @for (region of regionList(); track region.region_id) {
                  <option
                    [value]="region.region_id"
                    [selected]="region.region_id === edit.user?.region_id"
                  >
                    {{ region.region_name }}
                  </option>
                }
              </select>
              <span class="hint"
                >Without a region, only administrators see this engineer. After a move, monthly
                region totals count all of their distance in the new region.</span
              >
            </label>
          }
          @if (formRole() === 'MANAGER') {
            <fieldset>
              <legend>Regions this manager sees</legend>
              @for (region of regionList(); track region.region_id) {
                <label class="check">
                  <input
                    type="checkbox"
                    name="region_ids"
                    [value]="region.region_id"
                    [checked]="edit.user?.region_ids?.includes(region.region_id)"
                  />
                  {{ region.region_name }}
                </label>
              } @empty {
                <p class="hint">Add a region first, on the Regions page.</p>
              }
              <span class="hint">Regions below a chosen region are included.</span>
            </fieldset>
          }
          <label
            >{{ edit.user ? 'New password' : 'Password' }}
            <input
              name="password"
              type="password"
              minlength="10"
              maxlength="500"
              autocomplete="new-password"
              [required]="!edit.user"
            />
            <span class="hint">{{
              edit.user
                ? 'Leave empty to keep the current one. A new password signs the user out; a phone keeps its records and uploads them after the next sign-in.'
                : 'At least 10 characters.'
            }}</span>
          </label>
          @if (edit.user && edit.user.username !== me().username) {
            <label
              >Status
              <select name="status">
                <option value="ACTIVE">Active</option>
                <option value="DISABLED" [selected]="edit.user.status === 'DISABLED'">
                  Disabled
                </option>
              </select>
              <span class="hint"
                >A disabled user is signed out and cannot sign in. Their history is kept.</span
              >
            </label>
          }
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
export class Users {
  /** Set by the button on the engineers page. */
  readonly add = input<string>();
  protected readonly label = ROLES;
  protected readonly roles = Object.entries(ROLES).map(([code, label]) => ({ code, label }));
  protected readonly search = signal('');
  protected readonly role = signal('');
  protected readonly status = signal('ACTIVE');
  protected readonly users = httpResource<{ items: UserRow[] }>(() => URL);
  protected readonly regions = httpResource<{ items: RegionRow[] }>(() => '/api/v1/admin/regions');
  protected readonly regionList = computed(() =>
    this.regions.hasValue() ? this.regions.value().items : [],
  );
  protected readonly rows = computed(() => {
    const text = this.search().trim().toLowerCase();
    return (this.users.hasValue() ? this.users.value().items : []).filter(
      (user) =>
        (!this.role() || user.role === this.role()) &&
        (!this.status() || user.status === this.status()) &&
        [user.display_name, user.username, user.employee_code ?? ''].some((value) =>
          value.toLowerCase().includes(text),
        ),
    );
  });
  /** The open form: `user` is null when a new one is being added. */
  protected readonly editing = signal<{ user: UserRow | null } | null>(null);
  protected readonly newRole = signal<Role>('ENGINEER');
  protected readonly formRole = computed(() => {
    const user = this.editing()?.user;
    return user ? user.role : this.newRole();
  });
  protected readonly done = signal('');
  protected saving = new Saving();
  private readonly auth = inject(Auth);
  protected readonly me = this.auth.me;
  private readonly http = inject(HttpClient);
  private readonly router = inject(Router);

  constructor() {
    const opened = effect(() => {
      if (!this.add() || !this.regions.hasValue()) return;
      opened.destroy();
      untracked(() => this.open(null));
      // Otherwise the form would open again when the page is reloaded.
      void this.router.navigate([], { replaceUrl: true });
    });
  }

  protected where(user: UserRow): string {
    if (user.role === 'ADMIN') return 'Everything';
    const ids = user.role === 'MANAGER' ? user.region_ids : [user.region_id];
    const names = this.regionList()
      .filter((region) => ids.includes(region.region_id))
      .map((region) => region.region_name);
    return names.join(', ') || '–';
  }

  protected open(user: UserRow | null): void {
    this.saving = new Saving();
    this.newRole.set('ENGINEER');
    this.done.set('');
    this.editing.set({ user });
  }

  protected async save(event: Event, user: UserRow | null): Promise<void> {
    event.preventDefault();
    const form = new FormData(event.target as HTMLFormElement);
    const body: Record<string, unknown> = Object.fromEntries(form);
    if (form.has('region_id')) body['region_id'] = form.get('region_id') || null;
    if (this.formRole() === 'MANAGER') body['region_ids'] = form.getAll('region_ids');
    if (!body['password']) delete body['password'];
    const request = user
      ? this.http.patch(`${URL}/${user.user_id}`, body)
      : this.http.post(URL, body);
    if (await this.saving.run(request)) {
      this.editing.set(null);
      this.done.set(`${body['display_name']} was saved.`);
      this.users.reload();
      this.auth.reload();
    }
  }
}
