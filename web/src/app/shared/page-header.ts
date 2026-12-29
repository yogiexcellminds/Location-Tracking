import { Component, input } from '@angular/core';

/** A page's title. What can be done on the page goes inside the element. */
@Component({
  selector: 'app-page-header',
  template: `
    <div>
      <h1>{{ heading() }}</h1>
      @if (about()) {
        <p>{{ about() }}</p>
      }
    </div>
    <ng-content />
  `,
  styles: `
    h1 {
      overflow-wrap: anywhere;
    }
    p {
      margin: 0.2rem 0 0;
      color: var(--muted);
    }
  `,
  host: { class: 'page-head' },
})
export class PageHeader {
  readonly heading = input.required<string>();
  readonly about = input('');
}
