import { Component } from '@angular/core';
import { RouterOutlet } from '@angular/router';
import { SubTabs } from '../../shared/sub-tabs';

@Component({
  selector: 'app-admin',
  imports: [RouterOutlet, SubTabs],
  template: `
    <app-sub-tabs label="Administration" base="/admin" [tabs]="tabs" />
    <router-outlet />
  `,
})
export class Admin {
  protected readonly tabs = [
    { id: 'users', label: 'Users' },
    { id: 'phones', label: 'Phones' },
    { id: 'regions', label: 'Regions' },
    { id: 'tracking', label: 'Tracking settings' },
  ];
}
