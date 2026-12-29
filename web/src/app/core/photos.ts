import { HttpClient } from '@angular/common/http';
import { Injectable, inject, signal } from '@angular/core';

interface Picture {
  engineer_id: string;
  employee_code: string;
  photo_id: string | null;
}

const REFRESH_MS = 60_000;

/**
 * Photos are private: the server checks who asks for each one, so an ordinary image address cannot
 * fetch them. They are requested like all other data and kept in this tab's memory only.
 */
@Injectable({ providedIn: 'root' })
export class Photos {
  private readonly http = inject(HttpClient);
  /** Addresses of the profile pictures, by employee code. */
  private readonly people = signal<ReadonlyMap<string, string>>(new Map());
  /** Local addresses of the photos received so far, by their address on the server. */
  private readonly files = signal<ReadonlyMap<string, string>>(new Map());
  private readonly asked = new Set<string>();
  private refreshedAt = -Infinity;

  /** Null while there is no picture, or it has not arrived. */
  ofPerson(employeeCode: string): string | null {
    const address = this.addressOf(employeeCode);
    return address ? this.file(address) : null;
  }

  addressOf(employeeCode: string): string | undefined {
    return this.people().get(employeeCode);
  }

  file(address: string): string | null {
    return this.files().get(address) ?? null;
  }

  fetch(address: string): void {
    if (this.asked.has(address)) return;
    this.asked.add(address);
    this.http.get(address, { responseType: 'blob' }).subscribe({
      next: (photo) => {
        // Taken away meanwhile.
        if (!this.asked.has(address)) return;
        this.files.update((files) => new Map(files).set(address, URL.createObjectURL(photo)));
      },
      // The initial stays, or the page says so. It is asked for again with the next refresh.
      error: () => undefined,
    });
  }

  /** Looks for changed profile pictures, at most once a minute. */
  refresh(): void {
    if (Date.now() - this.refreshedAt < REFRESH_MS) return;
    this.refreshedAt = Date.now();
    this.http.get<{ items: Picture[] }>('/api/v1/engineer-photos').subscribe({
      next: ({ items }) => {
        for (const address of [...this.asked])
          if (!this.files().has(address)) this.asked.delete(address);
        this.people.set(new Map());
        this.learn(items);
      },
      error: () => undefined,
    });
  }

  learn(pictures: Picture[]): void {
    const known = this.people();
    const people = new Map(known);
    for (const { engineer_id, employee_code, photo_id } of pictures) {
      if (photo_id) {
        people.set(
          employee_code,
          `/api/v1/engineers/${engineer_id}/photo?small=true&v=${photo_id}`,
        );
      } else {
        people.delete(employee_code);
      }
    }
    if (
      people.size === known.size &&
      [...people].every(([code, address]) => known.get(code) === address)
    )
      return;
    this.people.set(people);
    this.forgetOld(new Set(people.values()));
  }

  private forgetOld(current: Set<string>): void {
    const old = [...this.files()].filter(
      ([address]) => address.startsWith('/api/v1/engineers/') && !current.has(address),
    );
    if (!old.length) return;
    const files = new Map(this.files());
    for (const [address, local] of old) {
      URL.revokeObjectURL(local);
      files.delete(address);
      this.asked.delete(address);
    }
    this.files.set(files);
  }
}
