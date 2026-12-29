import { HttpClient, HttpErrorResponse } from '@angular/common/http';
import { Component, inject, input, signal } from '@angular/core';
import { firstValueFrom } from 'rxjs';
import { errorMessage, toParams } from '../core/api';
import { Filters } from '../core/models';
import { Icon } from './icon';

/** Downloads the rows of the current selection, all pages of them. */
@Component({
  selector: 'app-export-buttons',
  imports: [Icon],
  template: `
    <span id="export-label">{{ busy() ? 'Preparing file…' : 'Export' }}</span>
    @for (format of formats; track format.id) {
      <button
        type="button"
        [disabled]="busy()"
        aria-describedby="export-label"
        (click)="download(format.id)"
      >
        <app-icon name="download" />{{ format.label }}
      </button>
    }
    @if (error()) {
      <p class="error" role="alert">{{ error() }}</p>
    }
  `,
  host: { class: 'export' },
})
export class ExportButtons {
  readonly report = input.required<string>();
  readonly filters = input.required<Filters>();
  protected readonly busy = signal(false);
  protected readonly error = signal('');
  protected readonly formats = [
    { id: 'xlsx', label: 'Excel' },
    { id: 'csv', label: 'CSV' },
    { id: 'pdf', label: 'PDF' },
  ];
  private readonly http = inject(HttpClient);

  protected async download(format: string): Promise<void> {
    this.busy.set(true);
    this.error.set('');
    try {
      const response = await firstValueFrom(
        this.http.post(
          '/api/v1/exports',
          { ...toParams(this.filters()), report: this.report(), format },
          { observe: 'response', responseType: 'blob' },
        ),
      );
      const name = /filename="([^"]+)"/.exec(response.headers.get('Content-Disposition') ?? '');
      const url = URL.createObjectURL(response.body!);
      const link = document.createElement('a');
      link.href = url;
      link.download = name?.[1] ?? `${this.report()}.${format}`;
      link.click();
      setTimeout(() => URL.revokeObjectURL(url), 60_000);
    } catch (error) {
      this.error.set(errorMessage(await readable(error)));
    } finally {
      this.busy.set(false);
    }
  }
}

/** Because a file was asked for, the server's explanation arrives as a file too. */
async function readable(error: unknown): Promise<unknown> {
  if (!(error instanceof HttpErrorResponse) || !(error.error instanceof Blob)) return error;
  const text = await error.error.text();
  try {
    return new HttpErrorResponse({ error: JSON.parse(text), status: error.status });
  } catch {
    return error;
  }
}
