import { Component, inject, input, signal } from '@angular/core';
import { Router } from '@angular/router';
import { errorMessage } from '../core/api';
import { Auth } from '../core/auth';
import { Brand } from '../shared/brand';
import { Dialog } from '../shared/dialog';
import { Icon } from '../shared/icon';

/** Invented, to show what the portal is for. Positions are percentages of the picture. */
const STOPS = [
  { id: '01', x: 44, y: 24, title: 'Start of the day', text: 'Tracking started, 9:05 AM' },
  { id: '02', x: 27, y: 45, title: 'First visit', text: '6.2 km, stopped for 25 min' },
  { id: '03', x: 33, y: 75, title: 'End of the day', text: '18.4 km travelled in total' },
  { id: '04', x: 76, y: 69, title: 'Second visit', text: '11.8 km, stopped for 40 min' },
];

@Component({
  selector: 'app-sign-in',
  imports: [Brand, Dialog, Icon],
  templateUrl: './sign-in.html',
  styleUrl: './sign-in.css',
})
export class SignIn {
  readonly expired = input<string>();
  protected readonly stops = STOPS;
  /** The example stop whose details are shown. */
  protected readonly stop = signal<(typeof STOPS)[number] | null>(null);
  protected readonly visible = signal(false);
  protected readonly help = signal<'password' | 'support' | null>(null);
  protected readonly busy = signal(false);
  protected readonly error = signal('');
  private readonly auth = inject(Auth);
  private readonly router = inject(Router);

  protected async submit(
    event: Event,
    username: string,
    password: string,
    keep: boolean,
  ): Promise<void> {
    event.preventDefault();
    this.busy.set(true);
    this.error.set('');
    try {
      await this.auth.signIn(username.trim(), password, keep);
      await this.router.navigateByUrl('/');
    } catch (error) {
      this.error.set(errorMessage(error));
    } finally {
      this.busy.set(false);
    }
  }
}
