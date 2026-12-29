import { Component, input } from '@angular/core';
import { RouterLink, RouterLinkActive } from '@angular/router';

/** Links between the pages of one section. */
@Component({
  selector: 'app-sub-tabs',
  imports: [RouterLink, RouterLinkActive],
  template: `
    <nav [attr.aria-label]="label()" class="tabs">
      @for (tab of tabs(); track tab.id) {
        <a [routerLink]="[base(), tab.id]" routerLinkActive="active" ariaCurrentWhenActive="page">{{
          tab.label
        }}</a>
      }
    </nav>
  `,
})
export class SubTabs {
  readonly label = input.required<string>();
  /** The address the tabs' ids are added to. */
  readonly base = input.required<string>();
  readonly tabs = input.required<{ id: string; label: string }[]>();
}
