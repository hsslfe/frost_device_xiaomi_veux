/*
 * SPDX-License-Identifier: Apache-2.0
 */
package org.lunaris.dolby.audio

import android.media.audiofx.AudioEffect
import org.lunaris.dolby.DolbyConstants.DsParam

/** Owns the sole session-zero effect and serializes access to its native handle. */
internal class DolbyEffectController(
    private val createEffect: () -> DolbyAudioEffect = { DolbyAudioEffect(100, 0) },
) {
    private var effect: DolbyAudioEffect? = null

    @Synchronized
    private fun <T> access(
        write: Boolean = false,
        retryInvalidOperation: Boolean = false,
        command: (DolbyAudioEffect) -> T,
    ): T {
        for (attempt in 0..1) {
            val current = effect ?: createEffect().also { effect = it }
            try {
                if (write && !current.hasControl()) {
                    // A read distinguishes a dead handle from another effect owner.
                    current.dsOn
                    throw ControlUnavailableException()
                }
                return command(current)
            } catch (failure: RuntimeException) {
                val recoverable = when (failure) {
                    is DolbyEffectCommandException ->
                        failure.status == AudioEffect.ERROR_DEAD_OBJECT ||
                            (retryInvalidOperation &&
                                failure.status == AudioEffect.ERROR_INVALID_OPERATION &&
                                runCatching { current.hasControl() }.getOrDefault(false))
                    is IllegalStateException -> true
                    else -> false
                }
                if (!recoverable) throw failure
                // Never create a second handle until the old one is released.
                try {
                    current.release()
                    effect = null
                } catch (releaseFailure: RuntimeException) {
                    failure.addSuppressed(releaseFailure)
                    throw failure
                }
                if (attempt == 1) throw failure
            }
        }
        error("Unreachable effect retry")
    }

    val dsOn: Boolean
        get() = access { it.dsOn && it.enabled }

    fun applyEnabledState(value: Boolean) = access(write = true, retryInvalidOperation = true) {
        val alreadySet = try {
            it.dsOn == value && it.enabled == value
        } catch (failure: DolbyEffectCommandException) {
            if (failure.status != AudioEffect.ERROR_INVALID_OPERATION) throw failure
            false
        }
        if (!alreadySet) it.dsOn = value
        check(it.dsOn == value && it.enabled == value) { "Dolby enable state was not applied" }
    }

    var profile: Int
        get() = access { it.profile }
        set(value) = access(write = true) { it.profile = value }

    fun resetProfileSpecificSettings(profile: Int) =
        access(write = true) { it.resetProfileSpecificSettings(profile) }

    fun setDapParameter(param: DsParam, values: IntArray, profile: Int) =
        access(write = true) { it.setDapParameter(param, values, profile) }

    fun setDapParameter(param: DsParam, value: Boolean, profile: Int) =
        access(write = true) { it.setDapParameter(param, value, profile) }

    fun setDapParameter(param: DsParam, value: Int, profile: Int) =
        access(write = true) { it.setDapParameter(param, value, profile) }

    fun getDapParameter(param: DsParam, profile: Int): IntArray =
        access { it.getDapParameter(param, profile) }

    fun getDapParameterBool(param: DsParam, profile: Int): Boolean =
        access { it.getDapParameterBool(param, profile) }

    fun getDapParameterInt(param: DsParam, profile: Int): Int =
        access { it.getDapParameterInt(param, profile) }

    private class ControlUnavailableException : RuntimeException("Dolby effect control unavailable")
}
