/*
 * SPDX-License-Identifier: Apache-2.0
 */
package org.lunaris.dolby.data

/** DAP uses 20 gains even when the editor displays fewer sliders. */
internal object PresetCurve {
    fun parse(value: String?): IntArray? {
        val fields = value?.substringBefore('|')?.split(',') ?: return null
        if (fields.size != 20) return null
        return IntArray(20) { fields[it].trim().toIntOrNull() ?: return null }
    }

    // Only associate a normalized response with a successful, observable change.
    fun confirmed(request: IntArray, before: IntArray, after: IntArray): Boolean {
        if (request.size != 20 || before.size != 20 || after.size != 20) return false
        if (request.contentEquals(after)) return true
        if (before.contentEquals(after) || after.all { it == 0 }) return false
        return request.indices.all { i ->
            after[i] in minOf(0, request[i])..maxOf(0, request[i])
        }
    }

    fun identify(actual: IntArray, saved: String?, response: String?): IntArray {
        val request = parse(saved) ?: return actual
        return if (actual.contentEquals(parse(response))) request else actual
    }
}
