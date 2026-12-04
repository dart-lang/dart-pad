// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// Let app preparation finish so tests can observe whether Run is triggered.
// These tests do not need a real analyzer or compiler.
export class Worker {
  constructor(pubHostedUrl) {
    this._pubHostedUrl = pubHostedUrl ?? '';
  }

  static async create(options) {
    return new Worker(options?.pubHostedUrl);
  }

  session(port) {
    let analyzerStartRequests = 0;
    port.onmessage = ({ data }) => {
      if (data === null) {
        port.close();
        return;
      }
      const request = JSON.parse(data.payload);
      if (request.method === 'workspace/startLanguageServer') {
        analyzerStartRequests++;
      }
      const readResult =
        request.params?.path === 'analyzer-start-requests'
          ? { text: String(analyzerStartRequests) }
          : request.params?.path === 'pub-hosted-url'
            ? { text: this._pubHostedUrl }
            : undefined;
      const result = {
        createWorkspace: { workspaceId: 1, workspaceFolder: '/workspace/' },
        'workspace/pub': { log: '' },
        // Test-only observation of actual analyzer startup requests and worker options.
        'workspace/readFileAsText': readResult,
      }[request.method];
      port.postMessage({
        payload: JSON.stringify({
          jsonrpc: '2.0',
          id: request.id,
          ...(result === undefined
            ? { error: { code: -32601, message: 'No analyzer or compiler in this fixture' } }
            : { result }),
        }),
      });
    };
  }
}
