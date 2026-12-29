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
  untracked,
  viewChild,
} from '@angular/core';
import * as L from 'leaflet';
import { Auth } from '../core/auth';
import { LiveRow, LiveStatus } from '../core/models';
import { Photos } from '../core/photos';
import { avatarColour, initialOf } from './avatar';
import { Icon } from './icon';
import { grouped } from './grouping';
import { escapeHtml } from './route-map';

const PIN = 40;
const MAX_ZOOM = 19;

/** A symbol as well as a colour, for people who cannot tell the colours apart. */
export const LIVE_LOOK: Record<
  LiveStatus,
  { label: string; tone: string; css: string; symbol: string }
> = {
  MOVING: { label: 'Moving', tone: 'good', css: 'moving', symbol: '➤' },
  STOPPED: { label: 'Stopped', tone: 'warn', css: 'stopped', symbol: '■' },
  OFFLINE: { label: 'Offline', tone: 'bad', css: 'old', symbol: '?' },
  NOT_TRACKING: { label: 'Not tracking', tone: '', css: 'old', symbol: '–' },
};

/** Everyone's latest position. Styles of the markers are in styles.css: Leaflet draws them. */
@Component({
  selector: 'app-live-map',
  imports: [Icon],
  template: `
    <div #map class="map"></div>
    <button type="button" (click)="toggleFull()">
      <app-icon name="expand" /><span class="hidden">Full screen</span>
    </button>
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
    button {
      position: absolute;
      top: 5.75rem;
      right: 10px;
      display: grid;
      place-items: center;
      width: 34px;
      min-height: 34px;
      padding: 0;
      border: 0;
      box-shadow: 0 1px 4px rgb(15 23 42 / 30%);
    }
    p {
      position: absolute;
      left: 0.75rem;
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
  private readonly photos = inject(Photos);
  private readonly zoom = signal(0);
  private readonly host: HTMLElement = inject<ElementRef<HTMLElement>>(ElementRef).nativeElement;
  private shown = '';
  private centred: string | null = null;

  constructor() {
    afterNextRender(() => {
      const map = L.map(this.element().nativeElement, { zoomControl: false }).setView([22, 79], 5);
      map.attributionControl.setPrefix(false);
      L.tileLayer(this.settings.tile_url, {
        maxZoom: MAX_ZOOM,
        attribution: escapeHtml(this.settings.attribution),
      })
        .on('tileerror', () => this.noBackground.set(true))
        .on('tileload', () => this.noBackground.set(false))
        .addTo(map);
      L.control.zoom({ position: 'topright' }).addTo(map);
      L.control.scale({ imperial: false }).addTo(map);
      map.on('zoomend', () => this.zoom.set(map.getZoom()));
      this.map.set(map);
    });
    inject(DestroyRef).onDestroy(() => this.map()?.remove());

    effect(() => {
      const map = this.map();
      this.zoom();
      if (map) this.draw(map, this.rows(), this.selected());
    });
    effect(() => {
      const wanted = this.rows().flatMap((row) => this.photos.addressOf(row.employee_code) ?? []);
      untracked(() => wanted.forEach((address) => this.photos.fetch(address)));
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

  /** The browser tells Leaflet about the new size itself. */
  protected toggleFull(): void {
    const change = document.fullscreenElement
      ? document.exitFullscreen()
      : this.host.requestFullscreen();
    change.catch(() => undefined); // Not allowed here; the map stays as it is.
  }

  private draw(map: L.Map, rows: LiveRow[], selected: string | null): void {
    const gone = new Set(this.markers.keys());
    const placed = rows.flatMap((row) => {
      const at = position(row)?.[0];
      return at ? [{ row, at, pixel: map.project(at, map.getZoom()) }] : [];
    });
    // The chosen one is never hidden in a group.
    const chosen = placed.filter(({ row }) => row.engineer_id === selected);
    const others = placed.filter(({ row }) => row.engineer_id !== selected);
    for (const people of [...chosen.map((one) => [one]), ...grouped(others, (o) => o.pixel, PIN)]) {
      const id = people.map(({ row }) => row.engineer_id).join(' ');
      gone.delete(id);
      const members = people.map(({ row }) => row);
      const { icon, name, look } =
        members.length > 1 ? groupLook(members) : this.personLook(members[0], id === selected);
      let known = this.markers.get(id);
      if (!known) {
        known = { marker: L.marker(people[0].at), look: '' };
        this.markers.set(id, known);
      }
      // Members move, so the click is for where they are now.
      known.marker.off('click').on('click', () =>
        members.length > 1
          ? this.openGroup(
              map,
              members,
              people.map(({ at }) => at),
            )
          : this.picked.emit(id),
      );
      if (known.look !== look) {
        known.look = look;
        known.marker.options.title = name;
        known.marker.options.alt = name;
        known.marker.setIcon(icon);
        known.marker.setZIndexOffset(id === selected ? 1000 : members[0].live ? 500 : 0);
      }
      known.marker.setLatLng(people[0].at).addTo(map);
    }
    for (const id of gone) {
      this.markers.get(id)!.marker.remove();
      this.markers.delete(id);
    }
  }

  private personLook(row: LiveRow, chosen: boolean) {
    const { css, symbol, label } = LIVE_LOOK[row.status];
    const name = `${row.engineer}, ${row.live ? label.toLowerCase() : 'last seen here'}`;
    const picture = this.photos.ofPerson(row.employee_code);
    const face = picture
      ? `<img src="${escapeHtml(picture)}" alt="">`
      : `<span style="background:${avatarColour(row.employee_code)}">${escapeHtml(initialOf(row.engineer))}</span>`;
    return {
      name,
      look: `${css} ${chosen} ${name} ${picture}`,
      icon: L.divIcon({
        className: `face ${css}${chosen ? ' chosen' : ''}`,
        html: `${face}<i>${symbol}</i><b>${escapeHtml(row.engineer)}</b>`,
        iconSize: [PIN, PIN],
      }),
    };
  }

  /** Zooms in until the group falls apart, or lists its people if they are in the same place. */
  private openGroup(map: L.Map, members: LiveRow[], at: L.LatLngTuple[]): void {
    const bounds = L.latLngBounds(at);
    const apart = grouped(at, (one) => map.project(one, MAX_ZOOM), PIN).length > 1;
    if (apart && map.getZoom() < MAX_ZOOM) {
      const zoom = map.getBoundsZoom(bounds.pad(0.2));
      map.setView(bounds.getCenter(), Math.min(MAX_ZOOM, Math.max(zoom, map.getZoom() + 1)));
      return;
    }
    const list = document.createElement('div');
    list.className = 'group-list';
    const popup = L.popup().setLatLng(bounds.getCenter()).setContent(list);
    for (const row of members) {
      const button = document.createElement('button');
      button.type = 'button';
      button.textContent = row.engineer;
      button.addEventListener('click', () => {
        popup.remove();
        this.picked.emit(row.engineer_id);
      });
      list.append(button);
    }
    popup.openOn(map);
  }
}

function groupLook(members: LiveRow[]) {
  const names = members.map((row) => row.engineer).join(', ');
  const live = members.some((row) => row.live);
  return {
    name: `${members.length} people: ${names}`,
    look: `${live} ${names}`,
    icon: L.divIcon({
      className: `group${live ? '' : ' old'}`,
      html: `${members.length}`,
      iconSize: [PIN, PIN],
    }),
  };
}

function position(row: LiveRow): [L.LatLngTuple] | null {
  return row.latitude === null || row.longitude === null ? null : [[row.latitude, row.longitude]];
}
