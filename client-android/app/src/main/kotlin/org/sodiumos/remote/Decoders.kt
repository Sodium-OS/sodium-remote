// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.os.Build
import org.sodiumos.remote.core.DecodeSupport

/**
 * The phone's video decoders, from the framework's own list (no Google service involved): for
 * each codec the stream may use, the best one for latency, and what to tell the host.
 */
object Decoders {
    const val HEVC = "video/hevc"
    const val AVC = "video/avc"
    const val AV1 = "video/av01"

    /** MIME type → decoder name, for `AndroidVideo`. Hardware first, then low latency. */
    val picks: Map<String, String> by lazy {
        val all = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder }
        listOf(HEVC, AVC, AV1).mapNotNull { mime ->
            all.filter { info -> info.supportedTypes.any { it.equals(mime, ignoreCase = true) } }
                .maxByOrNull { score(it, mime) }
                ?.let { mime to it.name }
        }.toMap()
    }

    private fun hardware(info: MediaCodecInfo) = info.isHardwareAccelerated && !info.isSoftwareOnly

    private fun score(info: MediaCodecInfo, mime: String): Int {
        var s = 0
        if (hardware(info)) s += 100
        if (Build.VERSION.SDK_INT >= 30 &&
            info.getCapabilitiesForType(mime).isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency)
        ) s += 10
        // Qualcomm's dedicated low-latency instance.
        if (info.name.endsWith(".low_latency")) s += 5
        return s
    }

    private fun hardwareFor(mime: String): Boolean {
        val name = picks[mime] ?: return false
        return MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { it.name == name && hardware(it) }
    }

    /** What to tell the host. HEVC 4:4:4 isn't decoded in hardware on phones, so it's never asked for. */
    fun support(): DecodeSupport {
        val hevc = hardwareFor(HEVC)
        val caps = picks[if (hevc) HEVC else AVC]?.let { name ->
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.firstOrNull { it.name == name }
                ?.getCapabilitiesForType(if (hevc) HEVC else AVC)?.videoCapabilities
        }
        return DecodeSupport(
            hevc = hevc,
            h264 = true,
            hevc444 = false,
            av1 = hardwareFor(AV1),
            maxWidth = (caps?.supportedWidths?.upper ?: 0).toUInt(),
            maxHeight = (caps?.supportedHeights?.upper ?: 0).toUInt(),
        )
    }
}
