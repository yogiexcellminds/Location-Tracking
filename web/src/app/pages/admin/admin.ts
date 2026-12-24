import { Component } from '@angular/core';
import { RouterLink, RouterLinkActive, RouterOutlet } from '@angular/router';

@Component({
  selector: 'app-admin',
  imports: [RouterLink, RouterLinkActive, RouterOutlet],
  template: `
    <nav aria-label="Administration">
      @for (link of links; track link.path) {
        <a [routerLink]="link.path" routerLinkActive="active" ariaCurrentWhenActive="page">{{
          link.label
        }}</a>
      }
    </nav>
    <router-outlet />
  `,
  styles: `
    nav {
      display: flex;
      flex-wrap: wrap;
      gap: 0.4rem;
      margin-bottom: 1.25rem;
    }
    a {
      padding: 0.35rem 0.8rem;
      color: var(--muted);
      text-decoration: none;
      border: 1px solid var(--line);
      border-radius: var(--radius);
      background: var(--surface);
    }
    a.active {
      color: var(--ink);
      border-color: var(--accent);
    }
  `,
})
export class Admin {
  protected readonly links = [
    { path: 'users', label: 'Users' },
    { path: 'phones', label: 'Phones' },
    { path: 'regions', label: 'Regions' },
    { path: 'tracking', label: 'Tracking settings' },
  ];
}
