/*
 * SPDX-License-Identifier: Apache-2.0
 */
package org.lunaris.dolby.data
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

fun main(args: Array<String>) {
    val document = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File(args.single()))
    val arrays = document.getElementsByTagName("string-array")
    val gains = (0 until arrays.length).map { arrays.item(it) }.single {
        it.attributes.getNamedItem("name").nodeValue == "dolby_preset_values"
    }.childNodes
    val presets = (0 until gains.length).map { gains.item(it) }.filter { it.nodeName == "item" }
        .map { checkNotNull(PresetCurve.parse(it.textContent)) }
    check(presets.size == 19)
    val flat = presets.first()
    for (p in presets) {
        val raw = p.joinToString(",")
        check(PresetCurve.confirmed(p, flat, p))
        for (mode in listOf(10, 15, 20)) {
            check(p.contentEquals(PresetCurve.parse("$raw|$mode")))
        }
        check(p.contentEquals(PresetCurve.identify(p, null, null)))
    }
    val rock = presets[1]
    check(rock[0] == 90)
    val limited = rock.clone().apply { this[0] = 80 }
    val raw = rock.joinToString(",")
    val response = limited.joinToString(",")
    check(PresetCurve.confirmed(rock, flat, limited))
    check(!PresetCurve.confirmed(rock, flat, flat))
    check(!PresetCurve.confirmed(rock, limited, limited))
    check(PresetCurve.identify(limited, raw, response).contentEquals(rock))
    val edited = limited.clone().apply { this[1]++ }
    check(PresetCurve.identify(edited, raw, response).contentEquals(edited))
    check(PresetCurve.parse("1,2|15") == null)
    check(PresetCurve.parse(null) == null)
    println("PASS: 19 presets, 3 saved modes, normalized Rock, manual edit, stale and malformed state")
}
