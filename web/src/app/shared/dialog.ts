import { AfterViewInit, Component, ElementRef, input, output, viewChild } from '@angular/core';

/** A modal window, open for as long as it is on the page. */
@Component({
  selector: 'app-dialog',
  template: `
    <dialog #dialog aria-labelledby="dialog-heading" (close)="closed.emit()">
      <h2 id="dialog-heading">{{ heading() }}</h2>
      <ng-content />
    </dialog>
  `,
  styles: `
    dialog {
      width: min(30rem, calc(100vw - 2rem));
      padding: 1.5rem;
      color: var(--ink);
      background: var(--surface);
      border: 1px solid var(--line);
      border-radius: var(--radius);
    }
    dialog::backdrop {
      background: rgb(27 37 48 / 45%);
    }
    h2 {
      font-size: 1.15rem;
      margin-bottom: 1rem;
    }
  `,
})
export class Dialog implements AfterViewInit {
  readonly heading = input.required<string>();
  readonly closed = output();
  private readonly dialog = viewChild.required<ElementRef<HTMLDialogElement>>('dialog');

  ngAfterViewInit(): void {
    this.dialog().nativeElement.showModal();
  }
}
