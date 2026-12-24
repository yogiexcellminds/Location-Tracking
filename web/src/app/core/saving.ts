import { signal } from '@angular/core';
import { Observable, firstValueFrom } from 'rxjs';
import { errorMessage } from './api';

/** The state of a form or button that changes something on the server. */
export class Saving {
  readonly busy = signal(false);
  readonly error = signal('');

  /** Sends the request once, and answers whether it succeeded. */
  async run(request: Observable<unknown>): Promise<boolean> {
    if (this.busy()) return false;
    this.busy.set(true);
    this.error.set('');
    try {
      await firstValueFrom(request);
      return true;
    } catch (error) {
      this.error.set(errorMessage(error));
      return false;
    } finally {
      this.busy.set(false);
    }
  }
}
