import { Component, computed, input } from '@angular/core';
import { errorMessage } from '../core/api';

interface Loadable {
  isLoading(): boolean;
  hasValue(): boolean;
  error(): unknown;
  reload(): boolean;
}

/** Says that data is loading, could not be loaded, or that there is none. */
@Component({
  selector: 'app-load-state',
  template: `
    @if (from().error()) {
      <p class="error" role="alert">
        {{ message() }}
        <button type="button" (click)="from().reload()">Try again</button>
      </p>
    } @else if (from().isLoading() && !from().hasValue()) {
      <p class="notice" role="status">Loading…</p>
    } @else if (empty()) {
      <p class="notice" role="status">{{ emptyText() }}</p>
    }
  `,
})
export class LoadState {
  readonly from = input.required<Loadable>();
  readonly empty = input(false);
  readonly emptyText = input('Nothing matches these filters.');
  protected readonly message = computed(() => errorMessage(this.from().error()));
}
