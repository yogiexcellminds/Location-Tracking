import { Component, computed, input, model } from '@angular/core';
import { PAGE_SIZE } from '../core/api';

@Component({
  selector: 'app-pager',
  template: `
    @if (total() > size) {
      <span>{{ offset() + 1 }}–{{ last() }} of {{ total().toLocaleString('en-IN') }}</span>
      <button type="button" [disabled]="offset() === 0" (click)="move(-size)">Previous</button>
      <button type="button" [disabled]="last() >= total()" (click)="move(size)">Next</button>
    }
  `,
  styles: `
    :host {
      display: flex;
      justify-content: flex-end;
      align-items: center;
      gap: 0.5rem;
      margin-top: 0.75rem;
      color: var(--muted);
    }
  `,
})
export class Pager {
  readonly total = input.required<number>();
  readonly offset = model.required<number>();
  protected readonly size = PAGE_SIZE;
  protected readonly last = computed(() => Math.min(this.offset() + PAGE_SIZE, this.total()));

  protected move(by: number): void {
    this.offset.update((offset) => Math.max(0, offset + by));
  }
}
