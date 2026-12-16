// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import { Extension, Text } from "@codemirror/state";
import {
  EditorView,
  closeHoverTooltips,
  getDialog,
  hasHoverTooltips,
  hoverTooltip,
  keymap,
  ViewPlugin,
} from "@codemirror/view";
import {
  LSPClient,
  Workspace,
  WorkspaceFile,
  LSPPlugin,
  serverCompletion,
  signatureHelp,
  formatKeymap,
  jumpToDefinitionKeymap,
  findReferencesKeymap,
  serverDiagnostics,
} from "@codemirror/lsp-client";
import {
  semanticHighlightingPlugin,
  semanticExtension,
} from "./semanticHighlighting";
import { LanguageSupport } from "@codemirror/language";
import {
  createRenameKeymap,
  renameTooltipField,
  type ApplyWorkspaceEdit,
} from "./rename";

/** Browser-facing operations exposed by one connected CodeMirror LSP client. */
export type LspClientBindings = {
  createExtension: (uri: string) => Extension;
  receiveFromServer: (msg: string) => void;
  dispose: () => void;
};

/** Handles a server notification before it reaches CodeMirror extensions. */
export type NotificationHandler = {
  method: string;
  callback: (client: LSPClient, params: any) => boolean;
};

/** Creates hover support that stays hidden while rename UI is active. */
function lspHoverTooltips() {
  return hoverTooltip(
    async (view, pos) => {
      if (
        view.state.field(renameTooltipField, false) ||
        getDialog(view, "cm-lsp-rename-panel")
      ) {
        return null;
      }
      const plugin = LSPPlugin.get(view);
      if (
        !plugin ||
        (plugin.client as any).hasCapability?.("hoverProvider") === false
      ) {
        return null;
      }
      plugin.client.sync();
      try {
        const result = await plugin.client.request<
          {
            position: { line: number; character: number };
            textDocument: { uri: string };
          },
          any
        >("textDocument/hover", {
          position: plugin.toPosition(pos),
          textDocument: { uri: plugin.uri },
        });
        if (!result) return null;
        if (
          view.state.field(renameTooltipField, false) ||
          getDialog(view, "cm-lsp-rename-panel")
        ) {
          return null;
        }
        return {
          pos: result.range ? plugin.fromPosition(result.range.start) : pos,
          end: result.range ? plugin.fromPosition(result.range.end) : pos,
          create() {
            const elt = document.createElement("div");
            elt.className = "cm-lsp-hover-tooltip cm-lsp-documentation";
            elt.innerHTML = plugin.docToHTML(result.contents);
            return { dom: elt };
          },
          above: true,
        };
      } catch {
        return null;
      }
    },
    {
      hideOn: (tr) => tr.docChanged,
      hoverTime: 300,
    },
  );
}

/** Returns the instance of the `ViewPlugin` that `hoverTooltip` creates. */
function hoverTooltipPlugin(hover: Extension): ViewPlugin<any> | undefined {
  const parts = (hover as { extension?: unknown }).extension;
  return Array.isArray(parts)
    ? parts.find((part) => part instanceof ViewPlugin)
    : undefined;
}

/**
 * Closes hover popups when the editor scrolls, then asks CodeMirror to look
 * for a new hover under the resting pointer.
 */
function refreshHoverTooltipsOnScroll(hover: Extension) {
  const hoverPlugin = hoverTooltipPlugin(hover);
  return ViewPlugin.define(
    () => ({ pointer: null as { x: number; y: number } | null }),
    {
      eventObservers: {
        mousemove(event) {
          this.pointer = { x: event.clientX, y: event.clientY };
        },
        mouseleave() {
          this.pointer = null;
        },
        scroll(_, view) {
          if (hasHoverTooltips(view.state)) {
            view.dispatch({ effects: closeHoverTooltips });
          }
          if (!this.pointer || !hoverPlugin) return;
          const { x, y } = this.pointer;
          const target = document.elementFromPoint(x, y);
          // Calls the hover plugin's own `mousemove` handler with a plain
          // object, because `hoverTooltip` only starts from a `mousemove` and
          // a real DOM event would end an active text selection.
          view
            .plugin(hoverPlugin)
            ?.mousemove?.({ clientX: x, clientY: y, target });
        },
      },
    },
  );
}

/**
 * Connects a shared CodeMirror LSP client to the supplied transport callbacks.
 *
 * `onWorkspaceEdit` is awaited for editor-initiated workspace operations so
 * callers can update open views and persist edits to files without editors.
 */
export function createLspClient(
  sendToServer: (msg: string) => void,
  rootUri: string,
  onDisplayFile: (uri: string) => any,
  onWorkspaceEdit: ApplyWorkspaceEdit,
  notificationHandlers: NotificationHandler[],
  language: LanguageSupport,
): LspClientBindings {
  let handlers: ((msg: string) => void)[] = [];
  let disposed = false;
  const transport = {
    send(message: string) {
      if (!disposed) sendToServer(message);
    },
    subscribe(callback: (message: string) => void) {
      handlers.push(callback);
    },
    unsubscribe(callback: (message: string) => void) {
      handlers = handlers.filter((h) => h !== callback);
    },
  };

  const handlersObj: {
    [method: string]: (client: LSPClient, params: any) => boolean;
  } = {};
  for (const handler of notificationHandlers) {
    handlersObj[handler.method] = handler.callback;
  }

  const hover = lspHoverTooltips();
  const client = new LSPClient({
    rootUri,
    timeout: 15000,
    workspace: (c) => new CMWorkspace(c, onDisplayFile),
    notificationHandlers: handlersObj,
    highlightLanguage: (name) => {
      if (!name || name === "dart") return language.language;
      return null;
    },
    extensions: [
      semanticExtension,
      renameTooltipField,
      {
        clientCapabilities: {
          window: {
            workDoneProgress: true,
          },
          workspace: {
            applyEdit: true,
            workspaceEdit: {
              documentChanges: true,
            },
            didChangeWatchedFiles: {
              dynamicRegistration: false,
            },
          },
          textDocument: {
            codeAction: {
              codeActionLiteralSupport: {
                codeActionKind: {
                  valueSet: [
                    "quickfix",
                    "refactor",
                    "refactor.extract",
                    "refactor.inline",
                    "refactor.rewrite",
                    "refactor.convert",
                  ],
                },
              },
              isPreferredSupport: true,
            },
          },
        },
      },
      serverCompletion(),
      [hover, refreshHoverTooltipsOnScroll(hover)],
      [
        keymap.of([
          ...formatKeymap,
          ...createRenameKeymap(onWorkspaceEdit),
          ...jumpToDefinitionKeymap,
          ...findReferencesKeymap,
        ]),
      ],
      signatureHelp(),
      serverDiagnostics(),
    ],
  }).connect(transport);

  return {
    createExtension: (uri: string) => [
      client.plugin(uri, "dart"),
      semanticHighlightingPlugin(client, uri),
    ],
    receiveFromServer: (msg: string) => {
      if (disposed) return;
      // CodeMirror has no server-request handlers. Acknowledge progress
      // creation here before its default handler rejects the request.
      const message = JSON.parse(msg);
      if (
        "id" in message &&
        message.method === "window/workDoneProgress/create"
      ) {
        transport.send(
          JSON.stringify({ jsonrpc: "2.0", id: message.id, result: null }),
        );
        return;
      }
      handlers.forEach((h) => h(msg));
    },
    dispose: () => {
      if (disposed) return;
      disposed = true;
      handlers = [];
      client.disconnect();

      // The upstream client does not clear in-flight request timers when it
      // disconnects. Resolve non-initialize requests with an empty result so
      // editor features such as hover do not report a timeout after unmount.
      const requests = (client as any).requests.splice(0);
      for (const request of requests) {
        clearTimeout(request.timeout);
        const isInitializeRequest =
          request.params?.clientInfo?.name === "@codemirror/lsp-client";
        if (!isInitializeRequest) request.resolve(null);
      }
    },
  };
}

/**
 * Representation of a workspace document tracked by the LSP.
 * Keeps track of the file URI, language type, document version,
 * text representation, and active CodeMirror EditorView.
 */
class CMWorkspaceFile implements WorkspaceFile {
  constructor(
    readonly uri: string,
    readonly languageId: string,
    public version: number,
    public doc: Text,
    public view: EditorView | null,
  ) {}

  getView() {
    return this.view;
  }
}

/**
 * Subclass of the @codemirror/lsp-client Workspace to support multiple open files.
 * Coordinates open/close events with the LSP, tracks document versions, syncs
 * unsynced edits on changes, and handles switching active files via the frontend callback.
 */
export class CMWorkspace extends Workspace {
  files: CMWorkspaceFile[] = [];
  private fileVersions: { [uri: string]: number } = Object.create(null);
  private pendingDisplayFiles: {
    [uri: string]: ((view: EditorView | null) => void)[];
  } = Object.create(null);

  constructor(
    client: any,
    private onDisplayFile?: (uri: string) => any,
  ) {
    super(client);
  }

  nextFileVersion(uri: string) {
    return (this.fileVersions[uri] = (this.fileVersions[uri] ?? -1) + 1);
  }

  /**
   * Scans all tracked workspace files and synchronizes any changes made in active
   * EditorViews to the LSP client, incrementing file versions accordingly.
   */
  syncFiles() {
    const result: any[] = [];
    for (const file of this.files) {
      if (!file.view) continue;
      const plugin = LSPPlugin.get(file.view);
      if (!plugin) continue;
      const changes = plugin.unsyncedChanges;
      if (!changes.empty) {
        result.push({ changes, file, prevDoc: file.doc });
        file.doc = file.view.state.doc;
        file.version = this.nextFileVersion(file.uri);
        plugin.clear();
      }
    }
    return result;
  }

  /**
   * Registers a file as open. Binds it to its CodeMirror view and notifies
   * the LSP client via `didOpen`.
   */
  openFile(uri: string, languageId: string, view: EditorView) {
    let file = this.getFile(uri) as CMWorkspaceFile | null;
    if (file) {
      if (file.view === view) return;

      // Keep the LSP document lifecycle balanced when a newly mounted editor
      // replaces the existing view before that view has been destroyed.
      if (file.view) this.client.didClose(uri);
      file.view = view;
      file.doc = view.state.doc;
      file.version = this.nextFileVersion(uri);
    } else {
      file = new CMWorkspaceFile(
        uri,
        languageId,
        this.nextFileVersion(uri),
        view.state.doc,
        view,
      );
      this.files.push(file);
    }
    this.client.didOpen(file);

    // Resolve any pending displayFile promises!
    if (this.pendingDisplayFiles[uri]) {
      this.pendingDisplayFiles[uri].forEach((resolve) => resolve(view));
      delete this.pendingDisplayFiles[uri];
    }
  }

  /**
   * Registers a file as closed by detaching the CodeMirror view and notifying
   * the LSP client via `didClose`.
   */
  closeFile(uri: string, view: EditorView) {
    const file = this.getFile(uri) as CMWorkspaceFile | null;
    if (file?.view === view) {
      file.view = null;
      this.client.didClose(uri);
    }
  }

  /**
   * Called by the LSP when a file needs to be displayed (e.g. following a definition/reference).
   * Triggers the callback `onDisplayFile` to switch tabs in the Jaspr application,
   * and returns a promise that resolves to the editor view once the file is opened.
   */
  displayFile(uri: string): Promise<EditorView | null> {
    const hasCallback = typeof this.onDisplayFile === "function";
    let promise: Promise<any> = Promise.resolve();
    if (hasCallback) {
      try {
        const res = this.onDisplayFile!(uri);
        if (res && typeof res.then === "function") {
          promise = res;
        }
      } catch (error) {
        return Promise.reject(error);
      }
    }

    const file = this.getFile(uri);
    if (file && file.getView()) {
      return promise.then(() => file.getView());
    }

    if (!hasCallback) {
      return Promise.resolve(null);
    }

    return new Promise((resolve, reject) => {
      if (!this.pendingDisplayFiles[uri]) {
        this.pendingDisplayFiles[uri] = [];
      }
      const resolveView = (view: EditorView | null) => {
        promise.then(() => resolve(view), reject);
      };
      this.pendingDisplayFiles[uri].push(resolveView);
      promise.catch((error) => {
        const pending = this.pendingDisplayFiles[uri];
        if (pending) {
          this.pendingDisplayFiles[uri] = pending.filter(
            (callback) => callback !== resolveView,
          );
          if (this.pendingDisplayFiles[uri].length === 0) {
            delete this.pendingDisplayFiles[uri];
          }
        }
        reject(error);
      });
    });
  }
}
