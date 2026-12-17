// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import { Extension, type Transaction } from "@codemirror/state";
import {
  closeHoverTooltips,
  EditorView,
  getDialog,
  hoverTooltip,
} from "@codemirror/view";
import { forEachDiagnostic, setDiagnosticsEffect } from "@codemirror/lint";
import { renameTooltipField } from "./rename";

export interface ToolbarAction {
  label: string;
  run: (
    view: EditorView,
    from: number,
    to: number,
    diagnostics: any[],
    hoverPos: number,
  ) => void;
  isAvailable?: (
    view: EditorView,
    from: number,
    to: number,
    diagnostics: any[],
  ) => boolean | Promise<boolean>;
}

function hideTooltip(tr: Transaction) {
  // The callback retains offsets separately from the mapped tooltip range.
  return (
    tr.docChanged ||
    tr.effects.some((effect) => effect.is(setDiagnosticsEffect))
  );
}

export function diagnosticHoverToolbar(actions: ToolbarAction[]): Extension {
  return hoverTooltip(
    (view, pos) => {
      if (
        view.state.field(renameTooltipField, false) ||
        getDialog(view, "cm-lsp-rename-panel")
      ) {
        return null;
      }
      const activeDiagnostics: any[] = [];
      forEachDiagnostic(view.state, (diagnostic, from, to) => {
        if (pos >= from && pos <= to) {
          activeDiagnostics.push({ from, to, diagnostic });
        }
      });

      if (activeDiagnostics.length === 0) return null;

      const from = Math.min(...activeDiagnostics.map((d) => d.from));
      const to = Math.max(...activeDiagnostics.map((d) => d.to));

      return {
        pos: from,
        end: to,
        above: true,
        arrow: true,
        create(view) {
          const dom = document.createElement("div");
          let hoverPos = pos;
          let dwellTimer: ReturnType<typeof setTimeout> | undefined;
          let destroyed = false;
          dom.className = "cm-diagnostic-hover-toolbar";
          dom.style.display = "none";
          dom.style.gap = "6px";
          dom.style.padding = "4px 6px";

          const cancelDwell = () => {
            if (dwellTimer !== undefined) clearTimeout(dwellTimer);
            dwellTimer = undefined;
          };
          const onMouseMove = (event: MouseEvent) => {
            cancelDwell();
            if (
              event.buttons ||
              !view.contentDOM.contains(event.target as Node)
            )
              return;
            const next = view.posAtCoords({
              x: event.clientX,
              y: event.clientY,
            });
            if (next == null || next < from || next > to) return;
            // Keep the deliberate hover target while the pointer crosses text
            // on its way to the toolbar.
            dwellTimer = setTimeout(() => {
              hoverPos = next;
            }, 300);
          };
          const onScroll = (event: Event) => {
            const target = event.target;
            if (
              target === document ||
              target === window ||
              target === view.scrollDOM ||
              (target instanceof Element && target.contains(view.dom))
            ) {
              cancelDwell();
              view.dispatch({ effects: closeHoverTooltips });
            }
          };

          for (const action of actions) {
            const button = document.createElement("button");
            button.type = "button";
            button.className = "cm-diagnostic-toolbar-btn";
            button.textContent = action.label;

            button.addEventListener("click", (e) => {
              e.preventDefault();
              e.stopPropagation();
              action.run(
                view,
                from,
                to,
                activeDiagnostics.map((d) => d.diagnostic),
                hoverPos,
              );
            });

            const showButton = () => {
              if (destroyed) return;
              dom.appendChild(button);
              dom.classList.add("cm-diagnostic-hover-toolbar-available");
              dom.style.display = "flex";
              if (dom.isConnected) view.requestMeasure();
            };

            if (!action.isAvailable) {
              showButton();
            } else {
              Promise.resolve(
                action.isAvailable(
                  view,
                  from,
                  to,
                  activeDiagnostics.map((d) => d.diagnostic),
                ),
              )
                .then((available) => {
                  if (available) showButton();
                })
                .catch(() => {});
            }
          }

          return {
            dom,
            mount() {
              view.dom.addEventListener("mousemove", onMouseMove);
              window.addEventListener("scroll", onScroll, true);
            },
            destroy() {
              destroyed = true;
              cancelDwell();
              view.dom.removeEventListener("mousemove", onMouseMove);
              window.removeEventListener("scroll", onScroll, true);
            },
          };
        },
      };
    },
    {
      hideOn: hideTooltip,
    },
  );
}
