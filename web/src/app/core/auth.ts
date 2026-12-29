import { HttpClient } from '@angular/common/http';
import { Injectable, computed, inject, signal } from '@angular/core';
import { CanActivateFn, Router } from '@angular/router';
import { firstValueFrom } from 'rxjs';
import { Me } from './models';

const REFRESH_KEY = 'refresh_token';

/** For this browser tab, or for the browser if the user asked to stay signed in. */
const storedToken = () => sessionStorage.getItem(REFRESH_KEY) ?? localStorage.getItem(REFRESH_KEY);

/**
 * Built-in sign-in, for development. When an identity provider is chosen, this file, the
 * interceptor and the sign-in page change; the other pages only use `me`.
 */
@Injectable({ providedIn: 'root' })
export class Auth {
  private readonly http = inject(HttpClient);
  private readonly router = inject(Router);
  private accessToken: string | null = null;
  private refreshing: Promise<string> | null = null;
  private readonly profile = signal<Me | null>(null);

  /** The signed-in user. Pages behind the `signedIn` guard can rely on it. */
  readonly me = computed(() => {
    const me = this.profile();
    if (!me) throw new Error('Not signed in');
    return me;
  });

  async signIn(username: string, password: string, keep = false): Promise<void> {
    const tokens = await firstValueFrom(
      this.http.post<{ access_token: string; refresh_token: string }>('/api/v1/auth/token', {
        username,
        password,
      }),
    );
    this.accessToken = tokens.access_token;
    this.forgetToken();
    // Without `keep` it is for this browser tab only, so that a reload does not sign the user out.
    (keep ? localStorage : sessionStorage).setItem(REFRESH_KEY, tokens.refresh_token);
    try {
      await this.loadProfile();
    } catch (error) {
      await this.revoke();
      throw error;
    }
  }

  async signOut(): Promise<void> {
    await this.revoke();
    // A full page load, so that nothing the user saw stays in memory.
    location.assign('/sign-in');
  }

  /** True when a user is signed in, restoring the session after a page reload. */
  async restore(): Promise<boolean> {
    if (this.profile()) return true;
    if (!storedToken()) return false;
    try {
      await this.loadProfile();
      return true;
    } catch {
      return false;
    }
  }

  token(): Promise<string> {
    return this.accessToken ? Promise.resolve(this.accessToken) : this.refresh();
  }

  /** Requests that fail together share one refresh. */
  refresh(): Promise<string> {
    this.refreshing ??= firstValueFrom(
      this.http.post<{ access_token: string }>('/api/v1/auth/refresh', {
        refresh_token: storedToken() ?? '-',
      }),
    )
      .then((answer) => (this.accessToken = answer.access_token))
      .finally(() => (this.refreshing = null));
    return this.refreshing;
  }

  /** Loads names and regions again after an administrator changed them. */
  reload(): void {
    // On failure the filters show the old names until the next page load.
    this.loadProfile().catch(() => undefined);
  }

  async expired(): Promise<void> {
    this.forget();
    await this.router.navigate(['/sign-in'], { queryParams: { expired: true } });
    // Only now: the page being left still shows the profile.
    this.profile.set(null);
  }

  private async loadProfile(): Promise<void> {
    this.profile.set(await firstValueFrom(this.http.get<Me>('/api/v1/me')));
  }

  private async revoke(): Promise<void> {
    const refresh_token = storedToken();
    this.forget();
    if (refresh_token) {
      await firstValueFrom(this.http.post('/api/v1/auth/logout', { refresh_token })).catch(
        () => undefined, // Signed out here even if the server cannot be reached.
      );
    }
  }

  private forget(): void {
    this.accessToken = null;
    this.forgetToken();
  }

  private forgetToken(): void {
    sessionStorage.removeItem(REFRESH_KEY);
    localStorage.removeItem(REFRESH_KEY);
  }
}

export const signedIn: CanActivateFn = async () => {
  const router = inject(Router);
  return (await inject(Auth).restore()) || router.parseUrl('/sign-in');
};

/** Use behind `signedIn`. The API refuses everyone else; this only avoids a useless page. */
export const adminOnly: CanActivateFn = () =>
  inject(Auth).me().role === 'ADMIN' || inject(Router).parseUrl('/');
