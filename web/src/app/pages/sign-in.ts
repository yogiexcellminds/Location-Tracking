import { Component, inject, input, signal } from '@angular/core';
import { Router } from '@angular/router';
import { errorMessage } from '../core/api';
import { Auth } from '../core/auth';

@Component({
  selector: 'app-sign-in',
  template: `
    <form (submit)="submit($event, username.value, password.value)">
      <h1>Field tracking</h1>
      <p>For managers and administrators.</p>
      @if (error() || expired()) {
        <p class="error" role="alert">
          {{ error() || 'Your session has ended. Please sign in again.' }}
        </p>
      }
      <label
        >Username
        <input #username name="username" autocomplete="username" autocapitalize="none" required />
      </label>
      <label
        >Password
        <input #password name="password" type="password" autocomplete="current-password" required />
      </label>
      <button class="primary" [disabled]="busy()">
        {{ busy() ? 'Signing in…' : 'Sign in' }}
      </button>
    </form>
  `,
  styles: `
    :host {
      display: grid;
      place-items: center;
      min-height: 100dvh;
      padding: 1rem;
    }
    form {
      display: grid;
      gap: 1rem;
      width: min(22rem, 100%);
      padding: 1.75rem;
      background: var(--surface);
      border: 1px solid var(--line);
      border-radius: var(--radius);
    }
    p {
      margin: 0;
    }
    label {
      display: grid;
      gap: 0.25rem;
    }
  `,
})
export class SignIn {
  readonly expired = input<string>();
  protected readonly busy = signal(false);
  protected readonly error = signal('');
  private readonly auth = inject(Auth);
  private readonly router = inject(Router);

  protected async submit(event: Event, username: string, password: string): Promise<void> {
    event.preventDefault();
    this.busy.set(true);
    this.error.set('');
    try {
      await this.auth.signIn(username.trim(), password);
      await this.router.navigateByUrl('/');
    } catch (error) {
      this.error.set(errorMessage(error));
    } finally {
      this.busy.set(false);
    }
  }
}
