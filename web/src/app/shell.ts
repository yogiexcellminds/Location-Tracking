import { Component, DestroyRef, inject, signal } from '@angular/core';
import { NavigationEnd, Router, RouterLink, RouterLinkActive, RouterOutlet } from '@angular/router';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { Auth } from './core/auth';
import { OpenAlerts } from './core/open-alerts';
import { initialOf } from './shared/avatar';
import { Brand } from './shared/brand';
import { Icon, IconName } from './shared/icon';

const REFRESH_MS = 60_000;

@Component({
  selector: 'app-shell',
  imports: [Brand, Icon, RouterLink, RouterLinkActive, RouterOutlet],
  template: `
    <header>
      <button
        type="button"
        aria-label="Menu"
        aria-controls="sidebar"
        [attr.aria-expanded]="open()"
        (click)="open.set(true)"
      >
        <app-icon name="menu" />
      </button>
      <app-brand />
    </header>
    @if (open()) {
      <div class="scrim" (click)="open.set(false)"></div>
    }
    <div id="sidebar" class="sidebar" [class.open]="open()">
      <div class="top">
        <app-brand />
        <button type="button" class="close" aria-label="Close menu" (click)="open.set(false)">
          <app-icon name="close" />
        </button>
      </div>
      <nav aria-label="Main">
        @for (link of links; track link.path) {
          <a [routerLink]="link.path" routerLinkActive="active" ariaCurrentWhenActive="page">
            <app-icon [name]="link.icon" />{{ link.label }}
            @if (link.path === '/alerts' && alerts.count()) {
              <span class="count"
                >{{ alerts.count() > 999 ? '999+' : alerts.count() }}
                <span class="hidden">open</span></span
              >
            }
          </a>
        }
      </nav>
      <div class="user">
        <span class="face" aria-hidden="true">{{ initial }}</span>
        <span class="name"
          >{{ auth.me().display_name }}
          <small>{{ auth.me().role === 'ADMIN' ? 'Administrator' : 'Manager' }}</small></span
        >
        <button type="button" (click)="auth.signOut()"><app-icon name="out" />Sign out</button>
      </div>
    </div>
    <main><router-outlet /></main>
  `,
  styleUrl: './shell.css',
  host: { '(document:keydown.escape)': 'open.set(false)' },
})
export class Shell {
  protected readonly auth = inject(Auth);
  protected readonly alerts = inject(OpenAlerts);
  protected readonly initial = initialOf(this.auth.me().display_name);
  /** On narrow screens the navigation is a drawer. */
  protected readonly open = signal(false);
  protected readonly links: { path: string; label: string; icon: IconName }[] = [
    { path: '/live', label: 'Live map', icon: 'map' },
    { path: '/engineers', label: 'Engineers', icon: 'people' },
    { path: '/trips', label: 'Trips', icon: 'trip' },
    { path: '/routes', label: 'Route playback', icon: 'play' },
    { path: '/insights', label: 'Insights', icon: 'chart' },
    { path: '/reports', label: 'Reports', icon: 'report' },
    { path: '/alerts', label: 'Alerts', icon: 'bell' },
    { path: '/logs', label: 'Logs', icon: 'history' },
    ...(this.auth.me().role === 'ADMIN'
      ? [{ path: '/admin', label: 'Admin', icon: 'settings' as const }]
      : []),
  ];

  constructor() {
    this.alerts.refresh();
    const timer = setInterval(() => {
      if (!document.hidden) this.alerts.refresh();
    }, REFRESH_MS);
    inject(DestroyRef).onDestroy(() => clearInterval(timer));
    inject(Router)
      .events.pipe(takeUntilDestroyed())
      .subscribe((event) => {
        if (event instanceof NavigationEnd) this.open.set(false);
      });
  }
}
