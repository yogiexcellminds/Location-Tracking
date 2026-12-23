import { Routes } from '@angular/router';
import { signedIn } from './core/auth';

export const routes: Routes = [
  {
    path: 'sign-in',
    title: 'Sign in',
    loadComponent: () => import('./pages/sign-in').then((m) => m.SignIn),
  },
  {
    path: '',
    canActivate: [signedIn],
    loadComponent: () => import('./shell').then((m) => m.Shell),
    children: [
      { path: '', pathMatch: 'full', redirectTo: 'engineers' },
      {
        path: 'engineers',
        title: 'Engineers',
        loadComponent: () => import('./pages/engineers').then((m) => m.Engineers),
      },
      {
        path: 'routes',
        title: 'Route playback',
        loadComponent: () => import('./pages/route-playback').then((m) => m.RoutePlayback),
      },
      { path: 'reports', pathMatch: 'full', redirectTo: 'reports/daily-distance' },
      {
        path: 'reports/:report',
        title: 'Reports',
        loadComponent: () => import('./pages/reports').then((m) => m.Reports),
      },
      {
        path: 'alerts',
        title: 'Alerts',
        loadComponent: () => import('./pages/alerts').then((m) => m.Alerts),
      },
      {
        path: 'logs',
        title: 'Logs',
        loadComponent: () => import('./pages/logs').then((m) => m.Logs),
      },
    ],
  },
  { path: '**', redirectTo: '' },
];
