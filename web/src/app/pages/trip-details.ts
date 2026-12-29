import { HttpClient, httpResource } from '@angular/common/http';
import { Component, computed, inject, input, signal } from '@angular/core';
import { RouterLink } from '@angular/router';
import { Format, km, tripDuration } from '../core/format';
import { Matching, RoadRoute, Trip } from '../core/models';
import { buildTrack } from '../core/track';
import { LoadState } from '../shared/load-state';
import { Avatar } from '../shared/avatar';
import { RouteMap } from '../shared/route-map';
import { TripPhotos } from '../shared/trip-photos';

@Component({
  selector: 'app-trip-details',
  imports: [Avatar, LoadState, RouteMap, RouterLink, TripPhotos],
  template: `
    <p class="back"><a routerLink="/trips">All trips</a></p>
    <app-load-state [from]="resource" />
    @if (trip(); as trip) {
      <div class="page-head">
        <h1>{{ trip.name }}</h1>
        @if (trip.status === 'ACTIVE') {
          <button type="button" (click)="refresh()">Refresh</button>
        }
      </div>
      <div class="layout">
        <section aria-label="Map">
          <app-route-map
            [track]="track()"
            [position]="null"
            [showNotCounted]="showNotCounted()"
            [road]="road()"
            [showRecorded]="showRecorded()"
          />
          @if (!track()) {
            <p class="now">No locations have been received for this trip.</p>
          }
        </section>
        <aside>
          <p class="total">
            <strong>{{ km(trip.distance_m) }} km</strong> travelled
          </p>
          <dl>
            <dt>Engineer</dt>
            <dd>
              <app-avatar [name]="trip.engineer" [code]="trip.employee_code" />
              {{ trip.engineer }} ({{ trip.employee_code }})
            </dd>
            <dt>Region</dt>
            <dd>{{ trip.region ?? 'No region' }}</dd>
            <dt>Started</dt>
            <dd>{{ format.dateTime(trip.started_at) }}</dd>
            <dt>Ended</dt>
            <dd>
              @if (trip.status === 'ACTIVE') {
                <span class="badge good">In progress</span>
              } @else {
                {{ format.dateTime(trip.ended_at) }}
              }
            </dd>
            <dt>Duration</dt>
            <dd>{{ tripDuration(trip) }}</dd>
            <dt>Location recorded</dt>
            <dd>every {{ trip.interval_seconds }} s</dd>
            @if (trip.travel_mode; as mode) {
              <dt>Travelled by</dt>
              <dd>{{ modes[mode] }}</dd>
            }
            @if (matching(); as matching) {
              <dt>Roads and paths</dt>
              <dd>{{ states[matching.status] }}</dd>
              @if (matching.matched_distance_m > 0) {
                <dt>Distance along them</dt>
                <dd>{{ km(matching.distance_m) }} km</dd>
              }
            }
            <dt>Points used</dt>
            <dd>{{ trip.points.length - notUsed() }}</dd>
            <dt>Points not used</dt>
            <dd>{{ notUsed() }}</dd>
            <dt>Phone</dt>
            <dd>{{ trip.device }}</dd>
          </dl>
          @if (road()) {
            <p class="now">
              Blue follows roads and paths. Orange connects recorded points where none fit.
            </p>
            <label class="check">
              <input
                type="checkbox"
                [checked]="showRecorded()"
                (change)="showRecorded.set($any($event.target).checked)"
              />
              Show recorded points
            </label>
          }
          @if (matching()?.status === 'FAILED') {
            <p class="now" role="status">
              Roads could not be looked for: {{ matching()?.error }}. The server tries again by
              itself.
            </p>
            <button type="button" [disabled]="asking()" (click)="matchAgain()">Try now</button>
            @if (problem(); as problem) {
              <p role="alert">{{ problem }}</p>
            }
          }
          @if (track()) {
            <label class="check">
              <input
                type="checkbox"
                [checked]="showNotCounted()"
                (change)="showNotCounted.set($any($event.target).checked)"
              />
              Show points that were not used
            </label>
          }
          <a
            routerLink="/routes"
            [queryParams]="{
              engineer: trip.engineer_id,
              day: format.dayOf(trip.started_at),
              trip: trip.trip_id,
            }"
            >Play back this trip</a
          >
        </aside>
      </div>
      @if (trip.photos.length) {
        <app-trip-photos [tripId]="trip.trip_id" [photos]="trip.photos" />
      }
    }
  `,
  styleUrl: './route-playback.css',
  styles: `
    .back {
      margin: 0 0 0.5rem;
    }
    h1 {
      overflow-wrap: anywhere;
    }
    dd {
      text-align: right;
    }
  `,
})
export class TripDetails {
  /** From the address. */
  readonly id = input.required<string>();

  protected readonly format = inject(Format);
  protected readonly km = km;
  protected readonly tripDuration = tripDuration;
  protected readonly resource = httpResource<Trip>(() => `/api/v1/trips/${this.id()}`);
  protected readonly trip = computed(() =>
    this.resource.hasValue() ? this.resource.value() : undefined,
  );
  protected readonly track = computed(() => buildTrack(this.trip()?.points ?? []));
  protected readonly notUsed = computed(() => this.track()?.notCounted.length ?? 0);
  protected readonly showNotCounted = signal(true);

  protected readonly modes = { WALKING: 'Walking', RUNNING: 'Running', DRIVING: 'Driving' };
  protected readonly states: Record<Matching['status'], string> = {
    PENDING: 'Being looked for',
    MATCHED: 'Found',
    PARTLY_MATCHED: 'Found for part of it',
    NOT_MATCHED: 'None fit',
    FAILED: 'Not available',
  };
  private readonly http = inject(HttpClient);
  /** If this fails, the page shows the recorded points, as it does without road matching. */
  private readonly route = httpResource<RoadRoute>(() =>
    this.trip()?.travel_mode ? `/api/v1/trips/${this.id()}/route` : undefined,
  );
  protected readonly matching = computed(() =>
    this.route.hasValue() ? this.route.value().matching : null,
  );
  /** Only when something was found on roads. */
  protected readonly road = computed(() =>
    this.route.hasValue() && this.route.value().kinds.includes('MATCHED')
      ? this.route.value()
      : null,
  );
  protected readonly showRecorded = signal(false);
  protected readonly asking = signal(false);
  protected readonly problem = signal('');

  protected refresh(): void {
    this.resource.reload();
    this.route.reload();
  }

  protected matchAgain(): void {
    this.asking.set(true);
    this.problem.set('');
    this.http.post(`/api/v1/trips/${this.id()}/match`, null).subscribe({
      next: () => {
        // The server looks for waiting trips every two seconds.
        setTimeout(() => {
          this.route.reload();
          this.asking.set(false);
        }, 4000);
      },
      error: () => {
        this.problem.set('This did not work. Try again later.');
        this.asking.set(false);
      },
    });
  }
}
