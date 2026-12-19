/*
 * SPDX-License-Identifier: Apache-2.0
 */
package org.lunaris.dolby.data

import org.lunaris.dolby.domain.models.BandGain
import org.lunaris.dolby.domain.models.BandMode
import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.roundToInt

/** The stock DAX3 backend accepts a single native 20-gain curve in every editor mode. */
internal object EqualizerCurve {
    private val native = listOf(
        47, 141, 234, 328, 469, 656, 844, 1031, 1313, 1688,
        2250, 3000, 3750, 4688, 5813, 7125, 9000, 11250, 13875, 19688
    )

    fun frequencies(mode: BandMode): List<Int> = when (mode) {
        BandMode.TEN_BAND -> listOf(0, 1, 2, 4, 6, 8, 10, 13, 16, 19).map { native[it] }
        BandMode.FIFTEEN_BAND -> listOf(0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 14, 16, 17, 18, 19).map { native[it] }
        BandMode.TWENTY_BAND -> native
    }

    fun parse(value: String?): IntArray? {
        val fields = value?.substringBefore('|')?.split(',') ?: return null
        if (fields.size != native.size) return null
        return IntArray(native.size) { fields[it].trim().toIntOrNull() ?: return null }
    }

    fun matches(expected: IntArray, actual: IntArray): Boolean =
        expected.size == native.size && actual.size == native.size &&
            expected.indices.all { abs(expected[it].toLong() - actual[it]) <= 1L }

    fun identify(actual: IntArray, candidates: Map<String, IntArray>, selected: String?): String? {
        if (selected != null && candidates[selected]?.let { matches(it, actual) } == true) {
            return selected
        }
        return candidates.entries.firstOrNull { matches(it.value, actual) }?.key
    }

    private fun interpolate(frequency: Int, centers: List<Int>, gains: IntArray): Int {
        val right = centers.indexOfFirst { it >= frequency }
        if (right < 0) return gains.last()
        if (right == 0 || centers[right] == frequency) return gains[right]
        val left = right - 1
        val weight = ln(frequency.toDouble() / centers[left]) /
            ln(centers[right].toDouble() / centers[left])
        return (gains[left] + weight * (gains[right] - gains[left])).roundToInt()
    }

    fun project(gains: IntArray, mode: BandMode): List<BandGain> {
        require(gains.size == native.size)
        return frequencies(mode).map { BandGain(it, interpolate(it, native, gains)) }
    }

    fun expand(bands: List<BandGain>, mode: BandMode): IntArray {
        require(bands.size == mode.bandCount)
        // Old 20-band exports used incorrect labels but still stored native gains in order.
        if (mode == BandMode.TWENTY_BAND) return bands.map { it.gain }.toIntArray()
        val sorted = bands.sortedBy { it.frequency }
        val centers = sorted.map { it.frequency }
        require(centers.first() > 0 && centers.zipWithNext().all { (a, b) -> a < b })
        val gains = sorted.map { it.gain }.toIntArray()
        return native.map { interpolate(it, centers, gains) }.toIntArray()
    }

    /** Apply just the requested slider delta, preserving the underlying full-resolution curve. */
    fun editBand(actual: IntArray, mode: BandMode, index: Int, gain: Int): IntArray {
        val visible = project(actual, mode)
        require(index in visible.indices)
        val delta = gain - visible[index].gain
        if (delta == 0) return actual.copyOf()
        if (mode == BandMode.TWENTY_BAND) return actual.copyOf().also { it[index] = gain }
        val changes = visible.mapIndexed { i, band -> band.copy(gain = if (i == index) delta else 0) }
        val nativeDelta = expand(changes, mode)
        return IntArray(native.size) { i ->
            if (nativeDelta[i] == 0) actual[i] else (actual[i] + nativeDelta[i]).coerceIn(-150, 150)
        }
    }
}
