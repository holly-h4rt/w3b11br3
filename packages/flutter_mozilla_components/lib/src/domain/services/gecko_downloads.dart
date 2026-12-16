/*
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'dart:async';

import 'package:flutter_mozilla_components/src/pigeons/gecko.g.dart';

final _apiInstance = GeckoDownloadsApi();

/// Refreshes in flight, by download id: native answers a refresh on
/// [GeckoDownloadEvents] without a sequence to correlate it.
final _pendingRefreshLink = <String, Completer<bool>>{};
bool _downloadEventsSetUp = false;

class _DownloadEvents extends GeckoDownloadEvents {
  @override
  Future<void> onRefreshLinkResult(String downloadId, bool success) async {
    _pendingRefreshLink.remove(downloadId)?.complete(success);
  }
}

class GeckoDownloadsService {
  final GeckoDownloadsApi _api;

  GeckoDownloadsService({GeckoDownloadsApi? api}) : _api = api ?? _apiInstance;

  /// Pauses, resumes, cancels or retries [downloadId], as its notification's
  /// buttons do.
  Future<void> controlDownload(String downloadId, DownloadControl control) {
    return _api.controlDownload(downloadId, control);
  }

  /// Re-resolves the address of [downloadId] after its link expired, and
  /// starts the download again from it.
  ///
  /// False when the address no longer resolves, or nothing answered within
  /// [timeout]; the download is then left as it was.
  Future<bool> refreshDownloadLink(
    String downloadId, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (!_downloadEventsSetUp) {
      _downloadEventsSetUp = true;
      GeckoDownloadEvents.setUp(_DownloadEvents());
    }

    final completer = Completer<bool>();
    _pendingRefreshLink[downloadId] = completer;
    try {
      await controlDownload(downloadId, DownloadControl.refreshLink);
      return await completer.future.timeout(timeout, onTimeout: () => false);
    } finally {
      _pendingRefreshLink.remove(downloadId);
    }
  }

  Future<void> copyInternetResource(
    String tabId, {
    required Uri url,
    Uri? referrerUrl,
    String? contentType,

    bool isPrivate = false,
  }) {
    return _api.copyInternetResource(
      tabId,
      ShareInternetResourceState(
        url: url.toString(),
        referrerUrl: referrerUrl?.toString(),
        private: isPrivate,
        contentType: contentType,
      ),
    );
  }

  Future<void> shareInternetResource(
    String tabId, {
    required Uri url,
    Uri? referrerUrl,
    String? contentType,

    bool isPrivate = false,
  }) {
    return _api.shareInternetResource(
      tabId,
      ShareInternetResourceState(
        url: url.toString(),
        referrerUrl: referrerUrl?.toString(),
        private: isPrivate,
        contentType: contentType,
      ),
    );
  }

  Future<void> requestDownload(
    String tabId, {
    required Uri url,
    String? fileName,
    bool? openInApp,
    bool? skipConfirmation,
    Uri? referrerUrl,
    bool isPrivate = false,
  }) {
    return _api.requestDownload(
      tabId,
      DownloadState(
        url: url.toString(),
        fileName: fileName,
        openInApp: openInApp,
        skipConfirmation: skipConfirmation,
        referrerUrl: referrerUrl?.toString(),
        private: isPrivate,
      ),
    );
  }

  Future<bool> openDownloadedFile({
    required String fileName,
    required String directoryPath,
    String? contentType,
  }) {
    return _api.openDownloadedFile(fileName, directoryPath, contentType);
  }

  /// Replicates the folder downloads are written to; null means the public
  /// Downloads folder.
  Future<void> setDownloadDirectory(String? directoryUri) {
    return _api.setDownloadDirectory(directoryUri);
  }
}
