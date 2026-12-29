import { Component } from '@angular/core';
import { Icon } from './icon';

export const APP_NAME = 'Track Sales';

@Component({
  selector: 'app-brand',
  imports: [Icon],
  template: `
    <app-icon name="pin" />
    <span
      ><strong>{{ name }}</strong
      ><small>Sales Field Tracking</small></span
    >
  `,
  styles: `
    :host {
      display: flex;
      align-items: center;
      gap: 0.75rem;
      color: #fff;
    }
    app-icon {
      padding: 0.5rem;
      font-size: 1.1rem;
      color: var(--navy);
      background: var(--cyan);
      border-radius: var(--radius-small);
    }
    span {
      display: grid;
    }
    strong {
      font-size: 1.15rem;
      line-height: 1.2;
    }
    small {
      color: #94a3b8;
    }
  `,
})
export class Brand {
  protected readonly name = APP_NAME;
}
