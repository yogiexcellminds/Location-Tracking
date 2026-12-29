import { HttpClient } from '@angular/common/http';
import {
  Component,
  DestroyRef,
  ElementRef,
  computed,
  effect,
  inject,
  signal,
  untracked,
  viewChild,
} from '@angular/core';
import { RouterLink } from '@angular/router';
import { Subscription } from 'rxjs';
import { errorMessage, toParams } from '../core/api';
import { Format, km } from '../core/format';
import { Photos } from '../core/photos';
import { Filters, LiveRow, LiveStatus } from '../core/models';
import { Avatar } from '../shared/avatar';
import { FilterBar } from '../shared/filter-bar';
import { PageHeader } from '../shared/page-header';
import { LIVE_LOOK, LiveMap } from '../shared/live-map';

const REFRESH_MS = 3_000;
/** Without a new answer for this long, nothing on screen may be called live. */
const OUTDATED_MS = 15_000;
/** Only people whose tracking is on are listed. */
const STATUSES: LiveStatus[] = ['MOVING', 'STOPPED', 'OFFLINE'];

@Component({
  selector: 'app-live',
  imports: [Avatar, FilterBar, LiveMap, PageHeader, RouterLink],
  templateUrl: './live.html',
  styleUrl: './live.css',
})
export class Live {
  protected readonly format = inject(Format);
  protected readonly km = km;
  protected readonly look = LIVE_LOOK;
  protected readonly filters = signal<Filters>({});
  protected readonly status = signal('');
  protected readonly search = signal('');
  protected readonly selectedId = signal<string | null>(null);
  protected readonly error = signal('');
  /** The answer, and when it came by this browser's clock. */
  private readonly answer = signal<{ items: LiveRow[]; at: number } | null>(null);
  private readonly clock = signal(Date.now());
  private readonly card = viewChild<ElementRef<HTMLElement>>('card');
  private readonly http = inject(HttpClient);
  private readonly photos = inject(Photos);
  private request?: Subscription;
  private timer?: ReturnType<typeof setTimeout>;

  protected readonly loaded = computed(() => this.answer() !== null);
  protected readonly updated = computed(() => this.answer()?.at);
  protected readonly outdated = computed(() => {
    const answer = this.answer();
    return !!answer && this.clock() - answer.at > OUTDATED_MS;
  });
  protected readonly all = computed<LiveRow[]>(() => {
    const items = this.answer()?.items ?? [];
    if (!this.outdated()) return items;
    // The connection to the server is lost: these are only where people were last seen.
    return items.map((row) =>
      row.live ? { ...row, live: false, connected: false, status: 'OFFLINE' } : row,
    );
  });
  protected readonly rows = computed(() => {
    const words = this.search().toLowerCase().split(/\s+/).filter(Boolean);
    return this.all().filter((row) => {
      if (this.status() && row.status !== this.status()) return false;
      const text = [row.engineer, row.employee_code, row.region, row.trip_name].join(' ');
      return words.every((word) => text.toLowerCase().includes(word));
    });
  });
  protected readonly selected = computed(() =>
    this.rows().find((row) => row.engineer_id === this.selectedId()),
  );
  protected readonly statuses = computed(() =>
    STATUSES.map((id) => ({
      id,
      label: LIVE_LOOK[id].label,
      count: this.all().filter((row) => row.status === id).length,
    })),
  );
  /** The map moves to show everyone when this changes, and otherwise stays where it is. */
  protected readonly view = computed(() =>
    JSON.stringify([this.filters(), this.status(), this.search()]),
  );

  constructor() {
    effect(() => {
      this.filters();
      untracked(() => {
        this.answer.set(null);
        this.load();
      });
    });
    effect(() => {
      // The details are below the map, where they may be out of sight.
      if (this.selectedId()) this.card()?.nativeElement.scrollIntoView?.({ block: 'nearest' });
    });
    const tick = setInterval(() => this.clock.set(Date.now()), 1_000);
    const visible = () => {
      if (!document.hidden) this.load();
    };
    document.addEventListener('visibilitychange', visible);
    inject(DestroyRef).onDestroy(() => {
      clearInterval(tick);
      clearTimeout(this.timer);
      this.request?.unsubscribe();
      document.removeEventListener('visibilitychange', visible);
    });
  }

  protected clear(): void {
    this.filters.set({});
    this.status.set('');
    this.search.set('');
  }

  protected load(): void {
    clearTimeout(this.timer);
    this.request?.unsubscribe();
    this.request = this.http
      .get<{ items: LiveRow[] }>('/api/v1/live', {
        params: { ...toParams(this.filters()), tracking: true },
      })
      .subscribe({
        next: ({ items }) => {
          this.error.set('');
          this.photos.learn(items);
          this.answer.set({ items, at: Date.now() });
          this.clock.set(Date.now());
          this.next();
        },
        error: (error) => {
          this.error.set(errorMessage(error));
          this.next();
        },
      });
  }

  /** After the answer, so that a slow connection never has two questions waiting. */
  private next(): void {
    // A tab nobody looks at does not ask; it catches up when it is shown again.
    if (!document.hidden) this.timer = setTimeout(() => this.load(), REFRESH_MS);
  }

  protected seen(row: LiveRow): string {
    if (!row.recorded_at) return 'No position yet';
    const day = this.format.dayOf(row.recorded_at) === this.format.today();
    const at = day ? this.format.time(row.recorded_at) : this.format.dateTime(row.recorded_at);
    return row.live ? `Live, ${at}` : `Last seen ${at}`;
  }

  protected speed(row: LiveRow): string {
    if (!row.live || row.speed_mps === null) return '–';
    return `${Math.round(row.speed_mps * 3.6)} km/h`;
  }
}
