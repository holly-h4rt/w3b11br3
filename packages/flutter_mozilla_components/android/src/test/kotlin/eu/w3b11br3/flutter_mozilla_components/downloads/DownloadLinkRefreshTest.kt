/*
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

package eu.w3b11br3.flutter_mozilla_components.downloads

import java.io.ByteArrayInputStream
import java.io.IOException
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import mozilla.components.browser.state.state.content.DownloadState
import mozilla.components.concept.fetch.Client
import mozilla.components.concept.fetch.Headers
import mozilla.components.concept.fetch.MutableHeaders
import mozilla.components.concept.fetch.Request
import mozilla.components.concept.fetch.Response
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The address a download's link is re-resolved to: where the engine's client
 * settled, and nothing when the link no longer resolves.
 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class DownloadLinkRefreshTest {
    @Test
    fun `a successful response gives the address the redirects settled on`() {
        val client = FakeClient {
            response(it, url = "https://cdn.example/file.zip?sig=fresh")
        }

        assertEquals(
            "https://cdn.example/file.zip?sig=fresh",
            DownloadLinkRefresh.resolve(client, download(currentBytesCopied = 0)),
        )
    }

    @Test
    fun `the probe asks only for the bytes already copied`() {
        val client = FakeClient { response(it) }

        DownloadLinkRefresh.resolve(client, download(currentBytesCopied = 1024))

        assertEquals(
            "bytes=1024-",
            client.requests.single().headers?.get(Headers.Names.RANGE),
        )
    }

    @Test
    fun `a download that copied nothing asks for the whole file`() {
        val client = FakeClient { response(it) }

        DownloadLinkRefresh.resolve(client, download(currentBytesCopied = 0))

        assertNull(client.requests.single().headers?.get(Headers.Names.RANGE))
    }

    @Test
    fun `an expired link that answers with an error resolves to nothing`() {
        val client = FakeClient { response(it, status = 403) }

        assertNull(DownloadLinkRefresh.resolve(client, download(currentBytesCopied = 1024)))
    }

    @Test
    fun `a network failure resolves to nothing`() {
        val client = FakeClient { throw IOException("offline") }

        assertNull(DownloadLinkRefresh.resolve(client, download(currentBytesCopied = 1024)))
    }

    @Test
    fun `only failed and paused downloads are worth re-resolving`() {
        assertTrue(DownloadLinkRefresh.isRefreshable(DownloadState.Status.FAILED))
        assertTrue(DownloadLinkRefresh.isRefreshable(DownloadState.Status.PAUSED))
        assertFalse(DownloadLinkRefresh.isRefreshable(DownloadState.Status.DOWNLOADING))
        assertFalse(DownloadLinkRefresh.isRefreshable(DownloadState.Status.COMPLETED))
        assertFalse(DownloadLinkRefresh.isRefreshable(DownloadState.Status.CANCELLED))
        assertFalse(DownloadLinkRefresh.isRefreshable(DownloadState.Status.INITIATED))
    }

    private fun download(currentBytesCopied: Long) = DownloadState(
        url = "https://example.com/file.zip?sig=expired",
        fileName = "file.zip",
        directoryPath = "/tmp",
        currentBytesCopied = currentBytesCopied,
        status = DownloadState.Status.FAILED,
    )

    private fun response(
        request: Request,
        url: String = request.url,
        status: Int = Response.SUCCESS,
    ) = Response(
        url = url,
        status = status,
        headers = MutableHeaders(),
        body = Response.Body(ByteArrayInputStream(ByteArray(0))),
    )

    private class FakeClient(private val respond: (Request) -> Response) : Client() {
        val requests = mutableListOf<Request>()

        override fun fetch(request: Request): Response {
            requests += request
            return respond(request)
        }
    }
}
