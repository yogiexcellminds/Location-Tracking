import { Component, inject } from '@angular/core';
import { RouterLink, RouterLinkActive, RouterOutlet } from '@angular/router';
import { Auth } from './core/auth';

@Component({
  selector: 'app-shell',
  imports: [RouterLink, RouterLinkActive, RouterOutlet],
  template: `
    <header>
      <strong>Field tracking</strong>
      <nav aria-label="Main">
        @for (link of links; track link.path) {
          <a [routerLink]="link.path" routerLinkActive="active" ariaCurrentWhenActive="page">{{
            link.label
          }}</a>
        }
      </nav>
      <span class="user">{{ auth.me().display_name }}</span>
      <button type="button" class="quiet" (click)="auth.signOut()">Sign out</button>
    </header>
    <main><router-outlet /></main>
  `,
  styles: `
    header {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      gap: 0.25rem 1rem;
      padding: 0 1.25rem;
      min-height: 3.25rem;
      background: var(--surface);
      border-bottom: 1px solid var(--line);
    }
    nav {
      display: flex;
      flex-wrap: wrap;
      gap: 0.25rem;
      flex: 1;
    }
    nav a {
      padding: 0.9rem 0.65rem 0.75rem;
      color: var(--muted);
      text-decoration: none;
      border-bottom: 3px solid transparent;
    }
    nav a:hover {
      color: var(--ink);
    }
    nav a.active {
      color: var(--ink);
      border-color: var(--accent);
    }
    @media (max-width: 48rem) {
      header {
        padding-top: 0.5rem;
      }
      strong {
        flex: 1;
      }
      nav {
        order: 1;
        flex: 1 0 100%;
        flex-wrap: nowrap;
        overflow-x: auto;
        white-space: nowrap;
      }
    }
    .user {
      color: var(--muted);
    }
    main {
      padding: 1.25rem;
      max-width: 100rem;
      margin: 0 auto;
    }
  `,
})
export class Shell {
  protected readonly auth = inject(Auth);
  protected readonly links = [
    { path: '/live', label: 'Live tracking' },
    { path: '/engineers', label: 'Engineers' },
    { path: '/trips', label: 'Trips' },
    { path: '/routes', label: 'Route playback' },
    { path: '/insights', label: 'Insights' },
    { path: '/reports', label: 'Reports' },
    { path: '/alerts', label: 'Alerts' },
    { path: '/logs', label: 'Logs' },
    ...(this.auth.me().role === 'ADMIN' ? [{ path: '/admin', label: 'Admin' }] : []),
  ];
}
