import { Component, computed, input, model } from '@angular/core';
import { PAGE_SIZE } from '../core/api';

@Component({
  selector: 'app-pager',
  template: `
    @if (total() > size) {
      <span class="shown"
        >Showing {{ offset() + 1 }} to {{ last() }} of {{ total().toLocaleString('en-IN') }}</span
      >
      <button type="button" [disabled]="offset() === 0" (click)="go(page() - 1)">Previous</button>
      @for (number of pages(); track $index) {
        @if (number) {
          <button
            type="button"
            [class.primary]="number === page()"
            [attr.aria-label]="'Page ' + number"
            [attr.aria-current]="number === page() ? 'page' : null"
            (click)="go(number)"
          >
            {{ number }}
          </button>
        } @else {
          <span>…</span>
        }
      }
      <button type="button" [disabled]="last() >= total()" (click)="go(page() + 1)">Next</button>
    }
  `,
  styles: `
    :host {
      display: flex;
      flex-wrap: wrap;
      justify-content: flex-end;
      align-items: center;
      gap: 0.5rem;
      margin-top: 0.75rem;
      color: var(--muted);
    }
    .shown {
      margin-right: auto;
    }
  `,
})
export class Pager {
  readonly total = input.required<number>();
  readonly offset = model.required<number>();
  protected readonly size = PAGE_SIZE;
  protected readonly last = computed(() => Math.min(this.offset() + PAGE_SIZE, this.total()));

  protected readonly page = computed(() => this.offset() / PAGE_SIZE + 1);
  /** The first, the last and those around the current page; null where some are left out. */
  protected readonly pages = computed(() => {
    const count = Math.ceil(this.total() / PAGE_SIZE);
    const near = [1, this.page() - 1, this.page(), this.page() + 1, count];
    const shown = [...new Set(near)].filter((n) => n >= 1 && n <= count).sort((a, b) => a - b);
    return shown.flatMap((n, i) => (i && n - shown[i - 1] > 1 ? [null, n] : [n]));
  });

  protected go(page: number): void {
    this.offset.set((page - 1) * PAGE_SIZE);
  }
}
