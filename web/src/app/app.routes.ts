import { Routes } from '@angular/router';
import { adminOnly, signedIn } from './core/auth';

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
        path: 'live',
        title: 'Live tracking',
        loadComponent: () => import('./pages/live').then((m) => m.Live),
      },
      { path: 'insights', pathMatch: 'full', redirectTo: 'insights/daily-activity' },
      {
        path: 'insights/:report',
        title: 'Insights',
        loadComponent: () => import('./pages/insights').then((m) => m.Insights),
      },
      {
        path: 'trips',
        title: 'Trips',
        loadComponent: () => import('./pages/trips').then((m) => m.Trips),
      },
      {
        path: 'trips/:id',
        title: 'Trip details',
        loadComponent: () => import('./pages/trip-details').then((m) => m.TripDetails),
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
      {
        path: 'admin',
        canActivate: [adminOnly],
        loadComponent: () => import('./pages/admin/admin').then((m) => m.Admin),
        children: [
          { path: '', pathMatch: 'full', redirectTo: 'users' },
          {
            path: 'users',
            title: 'Users',
            loadComponent: () => import('./pages/admin/users').then((m) => m.Users),
          },
          {
            path: 'phones',
            title: 'Phones',
            loadComponent: () => import('./pages/admin/phones').then((m) => m.Phones),
          },
          {
            path: 'regions',
            title: 'Regions',
            loadComponent: () => import('./pages/admin/regions').then((m) => m.Regions),
          },
          {
            path: 'tracking',
            title: 'Tracking settings',
            loadComponent: () => import('./pages/admin/tracking').then((m) => m.Tracking),
          },
        ],
      },
    ],
  },
  { path: '**', redirectTo: '' },
];
