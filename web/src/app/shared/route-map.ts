import {
  Component,
  DestroyRef,
  ElementRef,
  afterNextRender,
  computed,
  effect,
  inject,
  input,
  output,
  signal,
  viewChild,
} from '@angular/core';
import * as L from 'leaflet';
import { Auth } from '../core/auth';
import { Format } from '../core/format';
import { RoadRoute } from '../core/models';
import { Position, TimedPoint, Track } from '../core/track';

const ROUTE = '#2563eb';
const GAP = '#5a6775';
const LOW_CONFIDENCE = '#c25a00';
const REJECTED = '#a9211f';
const REASONS: Record<string, string> = {
  POOR_ACCURACY: 'poor GPS accuracy',
  IMPLAUSIBLE_SPEED: 'impossible speed',
  INACCURATE_START: 'wrong place at the start',
  MOCK_LOCATION: 'fake location',
  FUTURE_TIMESTAMP: 'wrong phone clock',
  DUPLICATE_TIMESTAMP: 'duplicate time',
};

@Component({
  selector: 'app-route-map',
  template: `
    <div #map class="map"></div>
    @if (noBackground()) {
      <p role="status">The map background could not be loaded. The route itself is complete.</p>
    }
  `,
  styles: `
    :host {
      position: relative;
      display: block;
      min-height: 20rem;
    }
    .map {
      position: absolute;
      inset: 0;
      background: #e6ebef;
      isolation: isolate;
    }
    p {
      position: absolute;
      left: 3.5rem;
      top: 0.6rem;
      margin: 0;
      padding: 0.3rem 0.6rem;
      background: var(--surface);
      border-radius: var(--radius);
      font-size: 0.85rem;
    }
  `,
})
export class RouteMap {
  readonly track = input.required<Track | null>();
  readonly position = input.required<Position | null>();
  readonly showNotCounted = input.required<boolean>();
  /** Drawn instead of the lines between points, which `showRecorded` adds below it. */
  readonly road = input<RoadRoute | null>(null);
  readonly showRecorded = input(true);
  /** The user picked a point on the map: its time in milliseconds. */
  readonly picked = output<number>();

  protected readonly noBackground = signal(false);
  private readonly element = viewChild.required<ElementRef<HTMLElement>>('map');
  private readonly settings = inject(Auth).me().map;
  private readonly format = inject(Format);
  private readonly map = signal<L.Map | null>(null);
  private readonly route = L.layerGroup();
  private readonly recorded = L.layerGroup();
  private readonly notCounted = L.layerGroup();
  private readonly marker = L.circleMarker([0, 0], {
    radius: 9,
    color: '#ffffff',
    weight: 3,
    fillColor: '#111a24',
    fillOpacity: 1,
    interactive: false,
    pane: 'marker',
  });
  private readonly bounds = computed(() => {
    const track = this.track();
    if (!track) return null;
    const accepted = track.stretches.flatMap(({ points }) => points);
    const points = accepted.length ? accepted : track.notCounted;
    return L.latLngBounds(points.map(latLng));
  });

  constructor() {
    afterNextRender(() => {
      const map = L.map(this.element().nativeElement, { preferCanvas: true }).setView([22, 79], 5);
      map.attributionControl.setPrefix(false);
      L.tileLayer(this.settings.tile_url, {
        maxZoom: 19,
        attribution: escapeHtml(this.settings.attribution),
      })
        .on('tileerror', () => this.noBackground.set(true))
        .on('tileload', () => this.noBackground.set(false))
        .addTo(map);
      L.control.scale({ imperial: false }).addTo(map);
      // Above the route and its labels.
      map.createPane('marker').style.zIndex = '660';
      map.getPane('marker')!.style.pointerEvents = 'none';
      this.recorded.addTo(map);
      this.route.addTo(map);
      this.map.set(map);
    });
    inject(DestroyRef).onDestroy(() => this.map()?.remove());

    effect(() => {
      const map = this.map();
      if (!map) return;
      this.draw(this.track(), this.road());
    });
    effect(() => {
      const map = this.map();
      if (!map) return;
      const bounds = this.bounds();
      map.invalidateSize();
      if (bounds)
        map.fitBounds(bounds, {
          paddingTopLeft: [30, 60],
          paddingBottomRight: [30, 30],
          maxZoom: 17,
        });
    });
    effect(() => {
      const map = this.map();
      if (!map) return;
      if (this.showRecorded() || !this.road()) this.recorded.addTo(map);
      else this.recorded.remove();
    });
    effect(() => {
      const map = this.map();
      if (!map) return;
      if (this.showNotCounted()) this.notCounted.addTo(map);
      else this.notCounted.remove();
    });
    effect(() => {
      const map = this.map();
      if (!map) return;
      const position = this.position();
      if (!position) {
        this.marker.remove();
        return;
      }
      this.marker.setLatLng([position.latitude, position.longitude]).addTo(map);
    });
  }

  private draw(track: Track | null, road: RoadRoute | null): void {
    this.route.clearLayers();
    this.recorded.clearLayers();
    this.notCounted.clearLayers();
    if (!track) return;
    for (const { from, to } of track.gaps) {
      L.polyline([latLng(from), latLng(to)], {
        color: GAP,
        weight: 2,
        dashArray: '4 8',
        interactive: false,
      }).addTo(this.route);
    }
    for (const { points } of track.stretches) {
      const line = road ? { color: GAP, weight: 1.5 } : { color: ROUTE, weight: 4 };
      L.polyline(points.map(latLng), { ...line, interactive: false }).addTo(this.recorded);
      for (const point of points) this.dot(point, road ? GAP : ROUTE, 3, this.recorded);
    }
    road?.lines.forEach((line, i) => {
      const color = road.kinds[i] === 'MATCHED' ? ROUTE : LOW_CONFIDENCE;
      L.polyline(line, { color, weight: 4, interactive: false }).addTo(this.route);
    });
    for (const point of track.notCounted) {
      const color = point.status === 'REJECTED' ? REJECTED : LOW_CONFIDENCE;
      this.dot(point, color, 5, this.notCounted);
    }
    const first = track.stretches[0]?.points[0];
    const last = track.stretches.at(-1)?.points.at(-1);
    if (first && last) {
      this.flag(first, 'Start');
      this.flag(last, 'End');
    }
  }

  private dot(point: TimedPoint, color: string, radius: number, layer: L.LayerGroup): void {
    L.circleMarker(latLng(point), {
      radius,
      color,
      weight: 2,
      fillColor: '#ffffff',
      fillOpacity: 1,
    })
      .bindTooltip(() => this.describe(point))
      .on('click', () => this.picked.emit(point.at))
      .addTo(layer);
  }

  private flag(point: TimedPoint, text: string): void {
    L.tooltip({ permanent: true, direction: 'top', offset: [0, -6] })
      .setLatLng(latLng(point))
      .setContent(text)
      .addTo(this.route);
  }

  private describe(point: TimedPoint): string {
    const lines = [this.format.time(point.at)];
    if (point.accuracy_m !== null) lines.push(`Accuracy ${Math.round(point.accuracy_m)} m`);
    if (point.speed_mps !== null) lines.push(`Speed ${Math.round(point.speed_mps * 3.6)} km/h`);
    if (point.battery_percent !== null) lines.push(`Battery ${point.battery_percent}%`);
    if (point.reason) lines.push(`Not counted: ${REASONS[point.reason] ?? point.reason}`);
    return lines.map(escapeHtml).join('<br>');
  }
}

function latLng(point: TimedPoint): L.LatLngTuple {
  return point.drawn;
}

export function escapeHtml(text: string): string {
  return text.replace(/[&<>"']/g, (character) => `&#${character.charCodeAt(0)};`);
}
