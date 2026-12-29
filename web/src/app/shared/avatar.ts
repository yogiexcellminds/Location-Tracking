import { Component, computed, effect, inject, input, untracked } from '@angular/core';
import { Photos } from '../core/photos';

/** White is readable on each of them. The same list is in mobile/lib/src/screens/avatar.dart. */
const COLOURS = [
  '#0b6e69',
  '#b3261e',
  '#6750a4',
  '#1f5fa8',
  '#8a4b08',
  '#2e6b2e',
  '#a0286a',
  '#4a5568',
];

export function avatarColour(employeeCode: string): string {
  let sum = 0;
  for (let i = 0; i < employeeCode.length; i++) sum = (sum * 31 + employeeCode.charCodeAt(i)) % 997;
  return COLOURS[sum % COLOURS.length];
}

export function initialOf(name: string): string {
  const [first] = new Intl.Segmenter().segment(name.trim());
  return first?.segment.toUpperCase() ?? '?';
}

/** An engineer's picture, or the first letter of the name. The name itself is always beside it. */
@Component({
  selector: 'app-avatar',
  template: `
    @if (picture(); as picture) {
      <img [src]="picture" alt="" />
    } @else {
      {{ initial() }}
    }
  `,
  styles: `
    :host {
      display: inline-grid;
      place-items: center;
      flex: none;
      width: 1.9rem;
      height: 1.9rem;
      overflow: hidden;
      font-weight: 600;
      line-height: 1;
      color: #fff;
      border-radius: 50%;
      vertical-align: middle;
    }
    :host(.large) {
      width: 4rem;
      height: 4rem;
      font-size: 1.8rem;
    }
    img {
      width: 100%;
      height: 100%;
      object-fit: cover;
    }
  `,
  host: { 'aria-hidden': 'true', '[style.background]': 'colour()' },
})
export class Avatar {
  readonly name = input.required<string>();
  /** The employee code. */
  readonly code = input.required<string>();
  private readonly photos = inject(Photos);
  protected readonly initial = computed(() => initialOf(this.name()));
  protected readonly colour = computed(() => avatarColour(this.code()));
  protected readonly picture = computed(() => this.photos.ofPerson(this.code()));

  constructor() {
    this.photos.refresh();
    effect(() => {
      const address = this.photos.addressOf(this.code());
      if (address) untracked(() => this.photos.fetch(address));
    });
  }
}
