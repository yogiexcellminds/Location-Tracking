import {
  Component,
  ElementRef,
  computed,
  effect,
  inject,
  input,
  signal,
  untracked,
  viewChild,
} from '@angular/core';
import { Format } from '../core/format';
import { TripPhoto } from '../core/models';
import { Photos } from '../core/photos';

/** Thumbnails of a trip's photos. Each opens on the whole screen. */
@Component({
  selector: 'app-trip-photos',
  template: `
    <h2>Photos ({{ photos().length }})</h2>
    <ul>
      @for (photo of photos(); track photo.photo_id; let index = $index) {
        <li>
          <button
            type="button"
            [attr.aria-label]="'Open photo ' + (index + 1)"
            (click)="open(index)"
          >
            @if (files.file(address(photo, true)); as local) {
              <img [src]="local" alt="" />
            } @else {
              Loading…
            }
          </button>
        </li>
      }
    </ul>
    <dialog #dialog aria-label="Trip photo" (keydown)="key($event)" (close)="shown.set(null)">
      @if (current(); as photo) {
        @if (files.file(address(photo, false)); as local) {
          <img [src]="local" [alt]="'Photo ' + (shown()! + 1) + ' of this trip'" />
        } @else {
          <p>Loading…</p>
        }
        <div class="bar">
          <button type="button" [disabled]="shown() === 0" (click)="move(-1)">Previous</button>
          <span>
            {{ shown()! + 1 }} of {{ photos().length }}, received
            {{ format.dateTime(photo.uploaded_at) }}
          </span>
          <button type="button" [disabled]="shown() === photos().length - 1" (click)="move(1)">
            Next
          </button>
          <button type="button" class="primary" (click)="dialog.close()">Close</button>
        </div>
      }
    </dialog>
  `,
  styles: `
    :host {
      display: block;
      margin-top: 1rem;
      padding: 1rem;
      background: var(--surface);
      border: 1px solid var(--line);
      border-radius: var(--radius);
    }
    h2 {
      margin-bottom: 0.75rem;
      font-size: 1.05rem;
    }
    ul {
      display: flex;
      flex-wrap: wrap;
      gap: 0.6rem;
      margin: 0;
      padding: 0;
      list-style: none;
    }
    li button {
      width: 8rem;
      height: 8rem;
      padding: 0;
      overflow: hidden;
    }
    li img {
      display: block;
      width: 100%;
      height: 100%;
      object-fit: cover;
    }
    dialog {
      width: min(96vw, 80rem);
      height: 94vh;
      max-width: none;
      max-height: none;
      padding: 0.75rem;
      background: var(--surface);
      border: 0;
      border-radius: var(--radius);
    }
    dialog[open] {
      display: grid;
      grid-template-rows: minmax(0, 1fr) auto;
      gap: 0.75rem;
    }
    dialog img {
      width: 100%;
      height: 100%;
      object-fit: contain;
    }
    dialog p {
      place-self: center;
    }
    dialog::backdrop {
      background: rgb(0 0 0 / 80%);
    }
    .bar {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      justify-content: center;
      gap: 0.75rem;
    }
  `,
})
export class TripPhotos {
  readonly tripId = input.required<string>();
  readonly photos = input.required<TripPhoto[]>();
  protected readonly files = inject(Photos);
  protected readonly format = inject(Format);
  protected readonly shown = signal<number | null>(null);
  protected readonly current = computed(() => this.photos()[this.shown() ?? -1]);
  private readonly dialog = viewChild.required<ElementRef<HTMLDialogElement>>('dialog');

  constructor() {
    effect(() => {
      const wanted = this.photos().map((photo) => this.address(photo, true));
      const current = this.current();
      if (current) wanted.push(this.address(current, false));
      untracked(() => wanted.forEach((address) => this.files.fetch(address)));
    });
  }

  protected address(photo: TripPhoto, small: boolean): string {
    return `/api/v1/trips/${this.tripId()}/photos/${photo.photo_id}${small ? '?small=true' : ''}`;
  }

  protected open(index: number): void {
    this.shown.set(index);
    this.dialog().nativeElement.showModal();
  }

  protected move(by: number): void {
    const next = (this.shown() ?? 0) + by;
    if (this.photos()[next]) this.shown.set(next);
  }

  protected key(event: KeyboardEvent): void {
    if (event.key === 'ArrowLeft') this.move(-1);
    if (event.key === 'ArrowRight') this.move(1);
  }
}
