import { HttpClient, httpResource } from '@angular/common/http';
import { Component, inject, signal } from '@angular/core';
import { TrackingPolicy } from '../../core/models';
import { Saving } from '../../core/saving';
import { LoadState } from '../../shared/load-state';

const URL = '/api/v1/admin/tracking-policy';

/** `unit` is how many of the stored unit make one of the unit on screen. Limits are the server's. */
const FIELDS: {
  key: Exclude<keyof TrackingPolicy, 'interval_seconds' | 'foot_interval_seconds'>;
  label: string;
  hint: string;
  unit: number;
  min: number;
  max: number;
}[] = [
  {
    key: 'max_accuracy_m',
    label: 'Worst accuracy that still counts (metres)',
    hint: 'Points less accurate than this are kept but add no distance.',
    unit: 1,
    min: 1,
    max: 500,
  },
  {
    key: 'stationary_radius_m',
    label: 'Movement treated as standing still (metres)',
    hint: 'Higher values remove more false distance from parked phones.',
    unit: 1,
    min: 0,
    max: 500,
  },
  {
    key: 'max_speed_mps',
    label: 'Fastest plausible speed when driving (km/h)',
    hint: 'A jump faster than this is rejected.',
    unit: 1 / 3.6,
    min: 1,
    max: 1260,
  },
  {
    key: 'gap_threshold_seconds',
    label: 'Silence that breaks the route when driving (minutes)',
    hint: 'No distance is added across the gap. At least twice the interval; raised automatically for engineers who chose a longer one.',
    unit: 60,
    min: 1,
    max: 1440,
  },
  {
    key: 'walking_max_speed_mps',
    label: 'Fastest walking speed (km/h)',
    hint: 'Faster points are rejected, with an allowance for GPS error.',
    unit: 1 / 3.6,
    min: 1,
    max: 72,
  },
  {
    key: 'running_max_speed_mps',
    label: 'Fastest running speed (km/h)',
    hint: 'Faster points are rejected, with an allowance for GPS error.',
    unit: 1 / 3.6,
    min: 1,
    max: 72,
  },
  {
    key: 'foot_gap_threshold_seconds',
    label: 'Silence that breaks a walk or run (seconds)',
    hint: 'Longer silences are drawn dashed and add no distance.',
    unit: 1,
    min: 30,
    max: 86400,
  },
  {
    key: 'heartbeat_timeout_seconds',
    label: 'Silence that raises an alert (minutes)',
    hint: 'Phones report every few minutes, so low values raise false alerts.',
    unit: 60,
    min: 5,
    max: 1440,
  },
  {
    key: 'max_future_skew_seconds',
    label: 'Phone clock allowed ahead of the server (minutes)',
    hint: 'Points dated further ahead are rejected.',
    unit: 60,
    min: 0,
    max: 1440,
  },
  {
    key: 'stop_radius_m',
    label: 'Size of a stop (metres)',
    hint: 'Insights count a stop when a phone stays within this distance. Applies to past days too.',
    unit: 1,
    min: 30,
    max: 1000,
  },
  {
    key: 'stop_seconds',
    label: 'Shortest stop (minutes)',
    hint: 'Shorter halts count as travel. Applies to past days too.',
    unit: 60,
    min: 2,
    max: 240,
  },
  {
    key: 'long_stop_seconds',
    label: 'Highlight stops from (minutes)',
    hint: 'Days with a stop at least this long are marked "Long stop".',
    unit: 60,
    min: 5,
    max: 1440,
  },
  {
    key: 'low_coverage_percent',
    label: 'Highlight coverage below (%)',
    hint: 'Coverage is the share of expected locations that arrived and could be used.',
    unit: 1,
    min: 1,
    max: 100,
  },
  {
    key: 'repeated_route_percent',
    label: 'Highlight repeated routes from (%)',
    hint: 'How much of a trip must match another one of the 30 days before it.',
    unit: 1,
    min: 50,
    max: 100,
  },
];

@Component({
  selector: 'app-admin-tracking',
  imports: [LoadState],
  template: `
    <div class="page-head"><h1>Tracking settings</h1></div>
    <app-load-state [from]="policy" />
    @if (policy.hasValue()) {
      <form class="form" (submit)="save($event, policy.value())" (input)="done.set('')">
        <p class="hint">
          These settings apply to all engineers. Distances already calculated stay as they are,
          unless a trip receives more points: that whole trip is then calculated with the new
          settings.
        </p>
        <label
          >Time between locations when driving
          <select name="interval_seconds">
            @for (option of intervals; track option.seconds) {
              <option
                [value]="option.seconds"
                [selected]="option.seconds === policy.value().interval_seconds"
              >
                {{ option.label }}
              </option>
            }
          </select>
          <span class="hint"
            >Used unless an engineer has chosen another in the app. Applies from the next trip. 5
            and 10 seconds use much more battery, mobile data and server storage.</span
          >
        </label>
        <label
          >Time between locations when walking or running
          <select name="foot_interval_seconds">
            @for (seconds of [5, 10]; track seconds) {
              <option
                [value]="seconds"
                [selected]="seconds === policy.value().foot_interval_seconds"
              >
                {{ seconds }} seconds
              </option>
            }
          </select>
          <span class="hint"
            >The phone compares several readings in this time and saves the most accurate one.
            Engineers cannot change it. Applies from the next trip.</span
          >
        </label>
        @for (field of fields; track field.key) {
          <label
            >{{ field.label }}
            <input
              type="number"
              required
              step="any"
              [name]="field.key"
              [min]="field.min"
              [max]="field.max"
              [value]="shown(policy.value()[field.key], field.unit)"
            />
            <span class="hint">{{ field.hint }}</span>
          </label>
        }
        @if (saving.error()) {
          <p class="error" role="alert">{{ saving.error() }}</p>
        }
        @if (done()) {
          <p class="done" role="status">{{ done() }}</p>
        }
        <div class="actions">
          <button class="primary" [disabled]="saving.busy()">
            {{ saving.busy() ? 'Saving…' : 'Save settings' }}
          </button>
        </div>
      </form>
    }
  `,
  styles: `
    form {
      max-width: 32rem;
      padding: 1.5rem;
      background: var(--surface);
      border: 1px solid var(--line);
      border-radius: var(--radius);
    }
  `,
})
export class Tracking {
  protected readonly fields = FIELDS;
  protected readonly intervals = [
    { seconds: 5, label: '5 seconds' },
    { seconds: 10, label: '10 seconds' },
    { seconds: 30, label: '30 seconds' },
    { seconds: 60, label: '1 minute' },
    { seconds: 120, label: '2 minutes' },
    { seconds: 300, label: '5 minutes' },
  ];
  protected readonly policy = httpResource<TrackingPolicy>(() => URL);
  protected readonly saving = new Saving();
  protected readonly done = signal('');
  private readonly http = inject(HttpClient);

  protected shown(stored: number, unit: number): number {
    return Math.round((stored / unit) * 100) / 100;
  }

  protected async save(event: Event, before: TrackingPolicy): Promise<void> {
    event.preventDefault();
    const form = new FormData(event.target as HTMLFormElement);
    const after: TrackingPolicy = {
      ...before,
      interval_seconds: Number(form.get('interval_seconds')),
      foot_interval_seconds: Number(form.get('foot_interval_seconds')),
    };
    for (const { key, unit } of FIELDS) {
      const entered = Number(form.get(key));
      // An untouched field keeps its exact value instead of the rounded one on screen.
      if (entered === this.shown(before[key], unit)) continue;
      after[key] = unit === 60 ? Math.round(entered * unit) : entered * unit;
    }
    this.done.set('');
    if (after.gap_threshold_seconds < 2 * after.interval_seconds) {
      // Otherwise every normal pair of points would be a gap, and all distances zero.
      this.saving.error.set(
        'The silence that breaks the route must be at least twice the time between locations.',
      );
      return;
    }
    if (await this.saving.run(this.http.put(URL, after))) {
      this.policy.set(after);
      this.done.set('Settings saved.');
    }
  }
}
