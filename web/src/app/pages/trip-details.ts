import { httpResource } from '@angular/common/http';
import { Component, computed, inject, input, signal } from '@angular/core';
import { RouterLink } from '@angular/router';
import { Format, km, tripDuration } from '../core/format';
import { Trip } from '../core/models';
import { buildTrack } from '../core/track';
import { LoadState } from '../shared/load-state';
import { RouteMap } from '../shared/route-map';

@Component({
  selector: 'app-trip-details',
  imports: [LoadState, RouteMap, RouterLink],
  template: `
    <p class="back"><a routerLink="/trips">All trips</a></p>
    <app-load-state [from]="resource" />
    @if (trip(); as trip) {
      <div class="page-head">
        <h1>{{ trip.name }}</h1>
        @if (trip.status === 'ACTIVE') {
          <button type="button" (click)="resource.reload()">Refresh</button>
        }
      </div>
      <div class="layout">
        <section aria-label="Map">
          <app-route-map [track]="track()" [position]="null" [showNotCounted]="showNotCounted()" />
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
            <dd>{{ trip.engineer }} ({{ trip.employee_code }})</dd>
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
            <dt>Points used</dt>
            <dd>{{ trip.points.length - notUsed() }}</dd>
            <dt>Points not used</dt>
            <dd>{{ notUsed() }}</dd>
            <dt>Phone</dt>
            <dd>{{ trip.device }}</dd>
          </dl>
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
}
