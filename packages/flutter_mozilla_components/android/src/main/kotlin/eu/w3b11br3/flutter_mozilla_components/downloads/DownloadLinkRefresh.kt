/*
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

package eu.w3b11br3.flutter_mozilla_components.downloads

import mozilla.components.browser.state.state.content.DownloadState
import mozilla.components.concept.fetch.Client
import mozilla.components.concept.fetch.Headers
import mozilla.components.concept.fetch.MutableHeaders
import mozilla.components.concept.fetch.Request
import mozilla.components.concept.fetch.isSuccess

/**
 * Re-resolves the address of a download whose link expired.
 *
 * The stored address is requested through the engine's client, so the request
 * carries the cookies and proxy settings the download itself needs, and the
 * response's URL is where the redirects settled — what a freshly signed link
 * looks like. The range keeps the probe to the bytes already copied.
 */
internal object DownloadLinkRefresh {
    /** Whether a download in [status] can be worth re-resolving. */
    fun isRefreshable(status: DownloadState.Status): Boolean = when (status) {
        DownloadState.Status.FAILED, DownloadState.Status.PAUSED -> true
        else -> false
    }

    /** The address [download] resolves to now, or null when it no longer does. */
    @Suppress("TooGenericExceptionCaught", "SwallowedException")
    fun resolve(client: Client, download: DownloadState): String? {
        val headers = MutableHeaders()
        if (download.currentBytesCopied > 0) {
            headers.set(Headers.Names.RANGE, "bytes=${download.currentBytesCopied}-")
        }

        return try {
            client.fetch(
                Request(
                    url = download.url,
                    headers = headers,
                    // A cached answer is the expired redirect again.
                    useCaches = false,
                ),
            ).use { response -> response.url.takeIf { response.isSuccess } }
        } catch (e: Exception) {
            null
        }
    }
}
