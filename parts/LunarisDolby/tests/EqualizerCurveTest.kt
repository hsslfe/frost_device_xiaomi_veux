/*
 * SPDX-License-Identifier: Apache-2.0
 */
package org.lunaris.dolby.data

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.lunaris.dolby.domain.models.BandGain
import org.lunaris.dolby.domain.models.BandMode

// Run with the repository's Kotlin compiler, together with Models.kt and EqualizerCurve.kt.
fun main(args: Array<String>) {
    check(BandMode.editorMode(null) == BandMode.TWENTY_BAND)
    check(BandMode.editorMode("invalid") == BandMode.TWENTY_BAND)
    for (mode in BandMode.values()) check(BandMode.editorMode(mode.value) == mode)
    check(BandMode.fromValue("invalid") == BandMode.TEN_BAND) // Legacy preset fallback.
    val doc = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File(args.single()))
    val arrays = doc.getElementsByTagName("string-array")
    fun array(name: String): List<String> {
        val node = (0 until arrays.length).map { arrays.item(it) as org.w3c.dom.Element }
            .single { it.getAttribute("name") == name }
        val items = node.getElementsByTagName("item")
        return (0 until items.length).map { items.item(it).textContent.trim() }
    }
    val names = array("dolby_preset_entries")
    val values = array("dolby_preset_values")
    check(names.size == values.size)
    val curves = names.zip(values).associate { (name, v) -> name to checkNotNull(EqualizerCurve.parse(v)) }
    check(curves.size == 19)
    for ((name, native) in curves) {
        for (mode in BandMode.values()) {
            val sliders = EqualizerCurve.project(native, mode)
            check(sliders.size == mode.bandCount)
            check(EqualizerCurve.identify(native, curves, null) == name)
            check(EqualizerCurve.parse(native.joinToString(",") + "|" + mode.value)!!.contentEquals(native))
            check(EqualizerCurve.expand(sliders, mode).size == 20)
            for ((i, slider) in sliders.withIndex()) {
                check(EqualizerCurve.editBand(native, mode, i, slider.gain).contentEquals(native))
                val target = if (slider.gain < 100) slider.gain + 10 else slider.gain - 10
                val edited = EqualizerCurve.editBand(native, mode, i, target)
                check(EqualizerCurve.project(edited, mode)[i].gain == target)
                check(!EqualizerCurve.matches(native, edited))
            }
            if (mode == BandMode.TWENTY_BAND) {
                check(EqualizerCurve.expand(sliders, mode).contentEquals(native))
            }
        }
    }
    val zero = IntArray(20)
    val rock = curves.values.elementAt(1)
    check(!EqualizerCurve.matches(rock, zero))
    check(!EqualizerCurve.matches(rock, IntArray(19)))
    check(EqualizerCurve.parse("1,2,3|15") == null)
    check(EqualizerCurve.parse(rock.joinToString(",", transform = { "bad" })) == null)
    check(EqualizerCurve.identify(rock, mapOf("a" to rock, "b" to rock), "b") == "b")
    check(EqualizerCurve.identify(zero, mapOf("a" to rock), "a") == null)
    for (mode in BandMode.values()) {
        val constant = EqualizerCurve.frequencies(mode).map { BandGain(it, 30) }
        check(EqualizerCurve.expand(constant, mode).all { it == 30 })
    }
    println("PASS: ${curves.size * BandMode.values().size} preset/mode combinations; every slider, native readback, saved mode, invalid data and duplicate-name selection.")
}
