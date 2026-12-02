// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.TextWatcher
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.sodiumos.remote.core.Device
import org.sodiumos.remote.core.PairingHost
import org.sodiumos.remote.core.RemoteClient
import org.sodiumos.remote.core.RemoteException
import org.sodiumos.remote.core.deviceCode

/** Where the pairing sheet stands: the Mac's `PairingPhase`, the same steps and the same words. */
sealed class PairPhase {
    object Entering : PairPhase()
    object Checking : PairPhase()
    object Wrong : PairPhase()
    object TooMany : PairPhase()
    object Expired : PairPhase()
    object NoComputer : PairPhase()
    data class Failed(val message: String) : PairPhase()
    data class Paired(val device: Device) : PairPhase()

    /** Typing does nothing now. */
    val blocksInput get() = this is Checking || this is TooMany || this is Expired || this is NoComputer || this is Paired
    /** A wrong or failed code: the next key clears the boxes. */
    val clearsOnNextKey get() = this is Wrong || this is Failed
    val dimsBoxes get() = this is Checking || this is TooMany || this is Expired || this is NoComputer
    /** Close and "Try a new code" instead of Cancel. */
    val offersNewCode get() = this is TooMany || this is Expired || this is NoComputer

    companion object {
        /** The Mac's mapping (AppController.phase(for:)). */
        fun of(c: Context, e: RemoteException?): PairPhase = when (e) {
            null -> NoComputer
            is RemoteException.WrongCode -> Wrong
            is RemoteException.PairingClosed -> when {
                "attempts" in e.reason || "too_many" in e.reason -> TooMany
                "expired" in e.reason -> Expired
                "not found" in e.reason || "not_found" in e.reason -> NoComputer
                else -> Failed(c.getString(R.string.pairing_closed))
            }
            is RemoteException.ServerBusy -> Failed(c.getString(R.string.server_busy))
            is RemoteException.Failed -> Failed(e.detail)
            else -> Failed(e.toString())
        }
    }
}

/**
 * Pair a computer, the Mac's way: type the six digits, and at the sixth the computers with a pairing window open
 * (on this network and through the server) are found and tried with the code, which never leaves this device
 * (SPAKE2 runs with it). The boxes are a size up for a finger, over the number keyboard; paste and the code the
 * keyboard offers from a message work too.
 */
class PairingSheet(
    activity: Activity,
    private val core: RemoteClient,
    /** Done (null) or Connect now with the new computer. */
    private val finished: (Device?, Boolean) -> Unit,
) : Sheet(activity) {
    private val scope = MainScope()
    private var job: Job? = null
    private var phase: PairPhase = PairPhase.Entering
    private var digits = ""
    private var submitted = false
    private var settingText = false

    private val field = EditText(activity).apply {
        inputType = InputType.TYPE_CLASS_NUMBER
        filters = arrayOf(InputFilter.LengthFilter(12))
        setAutofillHints("smsOTPCode")
        importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_YES
        background = null
        setTextColor(Color.TRANSPARENT)
        isCursorVisible = false
        alpha = 0.011f
        contentDescription = activity.getString(R.string.pairing_code)
        setOnFocusChangeListener { _, _ -> update() }
        addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun afterTextChanged(s: Editable?) {
                if (!settingText) take(s?.toString() ?: "")
            }
        })
    }
    private val boxes = List(6) { box() }
    private val message = TextView(activity)

    init {
        setOnDismissListener { job?.cancel(); scope.cancel() }
        render()
    }

    override fun onStart() {
        super.onStart()
        focusField()
    }

    private fun render() {
        body.removeAllViews()
        add(title(context.getString(R.string.pair_computer)))
        val p = phase
        if (p is PairPhase.Paired) {
            add(paired(p.device), top = 18)
        } else {
            add(kit.text(context.getString(R.string.type_code), Kit.Type.Sub, R.color.text2), top = 4)
            add(entry(), top = 22)
        }
        add(buttons(), top = 22)
        locked = p is PairPhase.Checking
    }

    // MARK: the code

    private fun entry(): View = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER_HORIZONTAL
        val row = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            boxes.forEachIndexed { i, b ->
                (b.parent as? ViewGroup)?.removeView(b)
                addView(b, LinearLayout.LayoutParams(0, kit.dp(56), 1f).apply {
                    if (i > 0) marginStart = kit.dp(if (i == 3) 14 else 8)
                })
            }
        }
        val stack = FrameLayout(context).apply {
            addView(row, FrameLayout.LayoutParams(-1, -2))
            (field.parent as? ViewGroup)?.removeView(field)
            addView(field, FrameLayout.LayoutParams(-1, kit.dp(56)))
            setOnClickListener { focusField() }
        }
        addView(stack, LinearLayout.LayoutParams(minOf(kit.dp(360), context.resources.displayMetrics.widthPixels - kit.dp(40)), -2))
        (message.parent as? ViewGroup)?.removeView(message)
        addView(message, LinearLayout.LayoutParams(-1, -2).apply { topMargin = kit.dp(14) })
        update()
    }

    private fun box(): TextView = TextView(context).apply {
        gravity = Gravity.CENTER
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 26f)
        typeface = Typeface.create(Typeface.DEFAULT, 600, false)
        fontFeatureSettings = "tnum"
        setTextColor(kit.color(R.color.text))
        maxWidth = kit.dp(48)
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /** The boxes and the line under them for the digits and the phase. */
    private fun update() {
        val p = phase
        boxes.forEachIndexed { i, b ->
            val current = p is PairPhase.Entering && i == digits.length && field.hasFocus()
            b.text = digits.getOrNull(i)?.toString() ?: if (current) "|" else ""
            b.setTextColor(kit.color(if (digits.getOrNull(i) == null) R.color.accent_ink else R.color.text))
            b.background = GradientDrawable().apply {
                setColor(kit.color(R.color.input))
                cornerRadius = kit.dpf(12)
                val ring = when {
                    p is PairPhase.Wrong -> R.color.danger
                    current -> R.color.accent_ink
                    else -> null
                }
                if (ring != null) setStroke(kit.dp(1.5f), kit.color(ring))
            }
            b.alpha = if (p.dimsBoxes) 0.55f else 1f
        }
        field.isEnabled = !p.blocksInput
        val (text, color, icon) = when (p) {
            PairPhase.Entering -> Triple(context.getString(if (digits.isEmpty()) R.string.code_where else R.string.code_paste), R.color.text2, null)
            PairPhase.Checking -> Triple(context.getString(R.string.checking), R.color.text2, null)
            PairPhase.Wrong -> Triple(context.getString(R.string.code_mismatch), R.color.danger, R.drawable.ic_error)
            PairPhase.TooMany -> Triple(context.getString(R.string.too_many_codes), R.color.danger, R.drawable.ic_error)
            PairPhase.Expired -> Triple(context.getString(R.string.code_expired), R.color.warning, R.drawable.ic_warning)
            PairPhase.NoComputer -> Triple(context.getString(R.string.no_computer_open), R.color.warning, R.drawable.ic_warning)
            is PairPhase.Failed -> Triple(p.message, R.color.danger, R.drawable.ic_error)
            is PairPhase.Paired -> Triple("", R.color.text2, null)
        }
        message.text = text
        message.gravity = Gravity.CENTER_HORIZONTAL
        message.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
        message.setTextColor(kit.color(color))
        message.minHeight = kit.dp(40)
        val d = icon?.let { context.getDrawable(it)!!.mutate().apply { setBounds(0, 0, kit.dp(16), kit.dp(16)); setTint(kit.color(color)) } }
        message.setCompoundDrawablesRelative(d, null, null, null)
        message.compoundDrawablePadding = kit.dp(6)
        // A screen reader hears what changed.
        message.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }

    private fun focusField() {
        if (phase.blocksInput) return
        field.requestFocus()
        field.post {
            (context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager).showSoftInput(field, 0)
            update()
        }
    }

    /** Digits only, at most six; a wrong code clears on the next key; the sixth digit submits once. */
    private fun take(raw: String) {
        if (phase.blocksInput) return setField(digits)
        var typed = raw
        if (phase.clearsOnNextKey) {
            typed = when {
                raw.length > digits.length && raw.startsWith(digits) -> raw.substring(digits.length)
                raw.length <= digits.length -> ""
                else -> raw
            }
            phase = PairPhase.Entering
        }
        digits = typed.filter { it in '0'..'9' }.take(6)
        setField(digits)
        if (digits.length == 6) {
            if (!submitted) {
                submitted = true
                submit(digits)
                return
            }
        } else {
            submitted = false
        }
        update()
    }

    private fun setField(s: String) {
        if (field.text.toString() == s) return
        settingText = true
        field.setText(s)
        field.setSelection(s.length)
        settingText = false
    }

    private fun submit(code: String) {
        if (job != null) return
        phase = PairPhase.Checking
        render()
        job = scope.launch {
            var hosts: List<PairingHost> = emptyList()
            var failure: RemoteException? = null
            try {
                hosts = core.discoverPairing(1_500u)
            } catch (e: RemoteException) {
                failure = e
            }
            var result: Device? = null
            for (h in hosts) {
                try {
                    result = core.pair(h, code)
                    break
                } catch (e: RemoteException) {
                    failure = e
                    if (e is RemoteException.WrongCode) continue
                    break
                }
            }
            job = null
            phase = when {
                result != null -> {
                    Log.i(App.TAG, "paired with ${result.name} (${deviceCode(result.id)})")
                    PairPhase.Paired(result)
                }
                hosts.isEmpty() && failure !is RemoteException.ServerBusy -> PairPhase.NoComputer
                else -> PairPhase.of(context, failure)
            }
            if (phase !is PairPhase.Paired && !phase.offersNewCode) submitted = false
            render()
            if (!phase.blocksInput) focusField()
        }
    }

    private fun tryNew() {
        digits = ""
        submitted = false
        setField("")
        phase = PairPhase.Entering
        render()
        focusField()
    }

    // MARK: paired

    private fun paired(d: Device): View = LinearLayout(context).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        addView(kit.cardIcon(R.drawable.ic_check, R.color.success_bg, R.color.success))
        addView(LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            addView(kit.text(context.getString(R.string.is_paired, d.name), Kit.Type.Headline))
            addView(kit.text(context.getString(R.string.key_saved, deviceCode(d.id)), Kit.Type.Sub, R.color.text2))
        }, LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = kit.dp(14) })
    }

    // MARK: buttons

    /** The Mac's buttons, sharing the row (Cancel; Close and Try a new code; Done and Connect now). */
    private fun buttons(): View {
        val p = phase
        return when {
            p is PairPhase.Paired -> kit.buttonRow(
                kit.button(context.getString(R.string.done), Kit.Kind.Secondary) { close(p.device, false) },
                kit.button(context.getString(R.string.connect_now), Kit.Kind.Primary) { close(p.device, true) },
            )
            p.offersNewCode -> kit.buttonRow(
                kit.button(context.getString(R.string.close), Kit.Kind.Secondary) { close(null, false) },
                kit.button(context.getString(R.string.try_new_code), Kit.Kind.Primary) { tryNew() },
            )
            else -> kit.buttonRow(kit.button(context.getString(R.string.cancel), Kit.Kind.Secondary) { close(null, false) })
        }
    }

    private fun close(d: Device?, connect: Boolean) {
        dismiss()
        finished(d, connect)
    }
}
