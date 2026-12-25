import { Injectable, inject } from '@angular/core';
import { Auth } from './auth';

/** Dates and names as the organisation reads them, whatever timezone the browser is in. */
@Injectable({ providedIn: 'root' })
export class Format {
  private readonly auth = inject(Auth);
  private readonly cache = new Map<string, Intl.DateTimeFormat>();

  dateTime(iso: string | null): string {
    if (!iso) return '–';
    return this.use('dateTime', {
      day: 'numeric',
      month: 'short',
      hour: '2-digit',
      minute: '2-digit',
      hourCycle: 'h23',
    }).format(new Date(iso));
  }

  time(at: string | number): string {
    return this.use('time', {
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
      hourCycle: 'h23',
    }).format(new Date(at));
  }

  /** A calendar date such as 2026-12-23, which has no timezone to convert. */
  day(date: string): string {
    return new Intl.DateTimeFormat('en-GB', {
      weekday: 'short',
      day: 'numeric',
      month: 'short',
      year: 'numeric',
      timeZone: 'UTC',
    }).format(new Date(`${date}T00:00:00Z`));
  }

  /** The organisation's calendar date at a moment, as 2026-12-23. */
  dayOf(at: string | Date): string {
    const parts = this.use('dayOf', {
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    }).formatToParts(new Date(at));
    const get = (type: string) => parts.find((part) => part.type === type)?.value;
    return `${get('year')}-${get('month')}-${get('day')}`;
  }

  today(): string {
    return this.dayOf(new Date());
  }

  event(code: string): string {
    return this.auth.me().event_labels[code] ?? code;
  }

  private use(name: string, options: Intl.DateTimeFormatOptions): Intl.DateTimeFormat {
    const key = `${name} ${this.auth.me().timezone}`;
    let format = this.cache.get(key);
    if (!format) {
      format = new Intl.DateTimeFormat('en-GB', {
        ...options,
        timeZone: this.auth.me().timezone,
      });
      this.cache.set(key, format);
    }
    return format;
  }
}

export function addDays(date: string, days: number): string {
  const result = new Date(`${date}T00:00:00Z`);
  result.setUTCDate(result.getUTCDate() + days);
  return result.toISOString().slice(0, 10);
}

export function km(metres: number, digits = 2): string {
  return (metres / 1000).toLocaleString('en-IN', {
    minimumFractionDigits: digits,
    maximumFractionDigits: digits,
  });
}

export function duration(milliseconds: number): string {
  const minutes = Math.round(milliseconds / 60_000);
  return minutes < 60 ? `${minutes} min` : `${Math.floor(minutes / 60)} h ${minutes % 60} min`;
}

export function tripDuration(trip: { started_at: string; ended_at: string | null }): string {
  return trip.ended_at ? duration(Date.parse(trip.ended_at) - Date.parse(trip.started_at)) : '–';
}
