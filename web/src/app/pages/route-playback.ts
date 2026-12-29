import { httpResource } from '@angular/common/http';
import { Component, computed, effect, inject, input, linkedSignal, signal } from '@angular/core';
import { Router, RouterLink } from '@angular/router';
import { Auth } from '../core/auth';
import { Format, addDays, duration, km } from '../core/format';
import { AlertRow, Page, Route } from '../core/models';
import { advance, buildTrack, positionAt } from '../core/track';
import { LoadState } from '../shared/load-state';
import { Avatar } from '../shared/avatar';
import { Icon } from '../shared/icon';
import { PageHeader } from '../shared/page-header';
import { RouteMap } from '../shared/route-map';

const SPEEDS = [
  { factor: 60, label: '1 min per second' },
  { factor: 300, label: '5 min per second' },
  { factor: 900, label: '15 min per second' },
];

@Component({
  selector: 'app-route-playback',
  imports: [Avatar, Icon, LoadState, PageHeader, RouteMap, RouterLink],
  templateUrl: './route-playback.html',
  styleUrl: './route-playback.css',
})
export class RoutePlayback {
  /** From the address, so a route can be bookmarked or sent to a colleague. */
  readonly engineer = input<string>();
  readonly day = input<string>();
  /** One trip of the day; without it, or with one of another day, the whole day is shown. */
  readonly trip = input<string>();

  protected readonly format = inject(Format);
  protected readonly me = inject(Auth).me;
  protected readonly duration = duration;
  protected readonly km = km;
  protected readonly speeds = SPEEDS;
  protected readonly today = this.format.today();
  protected readonly person = computed(() =>
    this.me().engineers.find(({ engineer_id }) => engineer_id === this.engineer()),
  );
  protected readonly date = computed(() => this.day() || this.today);

  protected readonly route = httpResource<Route>(() => {
    const engineer_id = this.engineer();
    return engineer_id
      ? { url: '/api/v1/routes', params: { engineer_id, day: this.date() } }
      : undefined;
  });
  private readonly dayAlerts = httpResource<Page<AlertRow>>(() => {
    const engineer_id = this.engineer();
    const params = { from_date: this.date(), to_date: this.date(), limit: 200 };
    return engineer_id ? { url: '/api/v1/alerts', params: { engineer_id, ...params } } : undefined;
  });
  protected readonly loaded = computed(() =>
    this.route.hasValue() ? this.route.value() : undefined,
  );
  protected readonly chosen = computed(() =>
    this.loaded()?.trips.find(({ trip_id }) => trip_id === this.trip()),
  );
  private readonly points = computed(() => {
    const points = this.loaded()?.points ?? [];
    const trip = this.chosen();
    return trip ? points.filter(({ session_id }) => session_id === trip.trip_id) : points;
  });
  protected readonly distance = computed(() =>
    this.points().reduce((sum, point) => sum + point.segment_distance_m, 0),
  );
  protected readonly track = computed(() => buildTrack(this.points()));
  protected readonly counted = computed(
    () => this.track()?.stretches.reduce((sum, { points }) => sum + points.length, 0) ?? 0,
  );
  /** Gaps, stops and alerts in one list, so a gap can be read next to what happened on the phone. */
  protected readonly happenings = computed(() => {
    const gaps = (this.track()?.gaps ?? []).map((gap) => ({
      at: gap.from.at,
      text: gap.stopped ? 'Tracking was off' : 'No location data',
      more: `until ${this.format.time(gap.to.at)}, ${duration(gap.to.at - gap.from.at)}`,
      alert: false,
    }));
    const trip = this.chosen();
    const alerts = (this.dayAlerts.hasValue() ? this.dayAlerts.value().items : [])
      .filter((row) => !trip || row.session_id === trip.trip_id)
      .map((row) => ({
        at: Date.parse(row.occurred_at),
        text: this.format.event(row.alert_type),
        more: row.source_type === 'INFERRED' ? 'inferred, not reported by the phone' : '',
        alert: true,
      }));
    const stops = (this.loaded()?.stops ?? [])
      .filter((stop) => !trip || stop.session_id === trip.trip_id)
      .map((stop) => {
        const [from, to] = [Date.parse(stop.started_at), Date.parse(stop.ended_at)];
        return {
          at: from,
          text: 'Stopped',
          more: `until ${this.format.time(to)}, ${duration(to - from)}`,
          alert: false,
        };
      });
    return [...gaps, ...stops, ...alerts].sort((a, b) => a.at - b.at);
  });

  protected readonly clock = linkedSignal(() => this.track()?.start ?? 0);
  protected readonly playing = linkedSignal({ source: this.track, computation: () => false });
  protected readonly speed = signal(SPEEDS[1].factor);
  protected readonly showNotCounted = signal(true);
  protected readonly position = computed(() => {
    const track = this.track();
    return track && positionAt(track, this.clock());
  });
  private readonly router = inject(Router);

  constructor() {
    effect((onCleanup) => {
      const track = this.track();
      if (!this.playing() || !track) return;
      let frame = 0;
      let last = performance.now();
      const step = (now: number) => {
        // Capped, so returning to a hidden tab does not skip part of the trip.
        const elapsed = Math.min(now - last, 100);
        last = now;
        this.clock.update((clock) => advance(track, clock, elapsed * this.speed()));
        if (this.clock() >= track.end) this.playing.set(false);
        else frame = requestAnimationFrame(step);
      };
      frame = requestAnimationFrame(step);
      onCleanup(() => cancelAnimationFrame(frame));
    });
  }

  /** Another engineer or day has other trips, so it starts with the whole day again. */
  protected choose(change: { engineer?: string; day?: string; trip?: string | null }): void {
    void this.router.navigate([], {
      queryParams: { trip: null, ...change },
      queryParamsHandling: 'merge',
    });
  }

  protected moveDay(days: number): void {
    this.choose({ day: addDays(this.date(), days) });
  }

  protected togglePlay(): void {
    const track = this.track();
    if (!track) return;
    if (!this.playing() && this.clock() >= track.end) this.clock.set(track.start);
    this.playing.update((playing) => !playing);
  }

  protected seek(at: number): void {
    const track = this.track();
    if (track) this.clock.set(Math.min(Math.max(at, track.start), track.end));
  }
}
