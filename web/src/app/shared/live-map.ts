import {
  Component,
  DestroyRef,
  ElementRef,
  afterNextRender,
  effect,
  inject,
  input,
  output,
  signal,
  viewChild,
} from '@angular/core';
import * as L from 'leaflet';
import { Auth } from '../core/auth';
import { LiveRow, LiveStatus } from '../core/models';
import { escapeHtml } from './route-map';

/** A symbol as well as a colour, for people who cannot tell the colours apart. */
export const LIVE_LOOK: Record<
  LiveStatus,
  { label: string; tone: string; css: string; symbol: string }
> = {
  MOVING: { label: 'Moving', tone: 'good', css: 'moving', symbol: '➤' },
  STOPPED: { label: 'Stopped', tone: 'warn', css: 'stopped', symbol: '■' },
  OFFLINE: { label: 'Offline', tone: 'bad', css: 'old', symbol: '?' },
  NOT_TRACKING: { label: 'Not tracking', tone: '', css: 'old off', symbol: '–' },
};

/** Everyone's latest position. Styles of the markers are in styles.css: Leaflet draws them. */
@Component({
  selector: 'app-live-map',
  template: `
    <div #map class="map"></div>
    @if (noBackground()) {
      <p role="status">The map background could not be loaded. The positions are complete.</p>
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
export class LiveMap {
  readonly rows = input.required<LiveRow[]>();
  /** Everyone is brought into view whenever this changes. */
  readonly view = input.required<string>();
  readonly selected = input.required<string | null>();
  readonly picked = output<string>();

  protected readonly noBackground = signal(false);
  private readonly element = viewChild.required<ElementRef<HTMLElement>>('map');
  private readonly settings = inject(Auth).me().map;
  private readonly map = signal<L.Map | null>(null);
  private readonly markers = new Map<string, { marker: L.Marker; look: string }>();
  private shown = '';
  private centred: string | null = null;

  constructor() {
    afterNextRender(() => {
      const map = L.map(this.element().nativeElement).setView([22, 79], 5);
      map.attributionControl.setPrefix(false);
      L.tileLayer(this.settings.tile_url, {
        maxZoom: 19,
        attribution: escapeHtml(this.settings.attribution),
      })
        .on('tileerror', () => this.noBackground.set(true))
        .on('tileload', () => this.noBackground.set(false))
        .addTo(map);
      L.control.scale({ imperial: false }).addTo(map);
      this.map.set(map);
    });
    inject(DestroyRef).onDestroy(() => this.map()?.remove());

    effect(() => {
      const map = this.map();
      if (map) this.draw(map, this.rows(), this.selected());
    });
    effect(() => {
      const map = this.map();
      const points = this.rows().flatMap((row) => position(row) ?? []);
      const view = this.view();
      if (!map || !points.length || view === this.shown) return;
      this.shown = view;
      map.invalidateSize();
      map.fitBounds(L.latLngBounds(points), { padding: [50, 50], maxZoom: 15 });
    });
    effect(() => {
      const map = this.map();
      const id = this.selected();
      const row = this.rows().find(({ engineer_id }) => engineer_id === id);
      if (!map || id === this.centred) return;
      this.centred = id;
      const at = row && position(row)?.[0];
      if (at) map.setView(at, Math.max(map.getZoom(), 14));
    });
  }

  private draw(map: L.Map, rows: LiveRow[], selected: string | null): void {
    const gone = new Set(this.markers.keys());
    for (const row of rows) {
      const at = position(row)?.[0];
      if (!at) continue;
      gone.delete(row.engineer_id);
      const chosen = row.engineer_id === selected;
      const { css, symbol, label } = LIVE_LOOK[row.status];
      const name = `${row.engineer}, ${row.live ? label.toLowerCase() : 'last seen here'}`;
      const look = `${css} ${chosen} ${name}`;
      let known = this.markers.get(row.engineer_id);
      if (!known) {
        const marker = L.marker(at).on('click', () => this.picked.emit(row.engineer_id));
        known = { marker, look: '' };
        this.markers.set(row.engineer_id, known);
      }
      if (known.look !== look) {
        known.look = look;
        known.marker.options.title = name;
        known.marker.options.alt = name;
        known.marker.setIcon(
          L.divIcon({
            className: `pin ${css}${chosen ? ' chosen' : ''}`,
            html: `${symbol}<b>${escapeHtml(row.engineer)}</b>`,
            iconSize: [26, 26],
          }),
        );
        known.marker.setZIndexOffset(chosen ? 1000 : row.live ? 500 : 0);
      }
      known.marker.setLatLng(at).addTo(map);
    }
    for (const id of gone) {
      this.markers.get(id)!.marker.remove();
      this.markers.delete(id);
    }
  }
}

function position(row: LiveRow): [L.LatLngTuple] | null {
  return row.latitude === null || row.longitude === null ? null : [[row.latitude, row.longitude]];
}
