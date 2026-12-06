package pl.interkom.audio

import com.getcapacitor.JSArray
import com.getcapacitor.JSObject
import com.twilio.audioswitch.AudioDevice
import io.livekit.android.audio.AudioSwitchHandler
import io.livekit.android.room.Room

/**
 * Wybór urządzenia dźwięku na Androidzie (głośnik, słuchawka przy uchu, słuchawki przewodowe, Bluetooth).
 * W trybie rozmowy Android przełącza mikrofon i wyjście razem – słuchawki Bluetooth albo przewodowe to ich mikrofon
 * i ich dźwięk, głośnik i słuchawka przy uchu to mikrofon telefonu. Dlatego jest jedna lista, a nie dwie.
 * Wybór (rodzaj urządzenia) jest zapamiętany w telefonie i nakładany ponownie, gdy urządzenie wróci.
 */
object IkRoutes {
    private var handler: AudioSwitchHandler? = null
    private var lastName = ""
    private val onChange: (List<AudioDevice>, AudioDevice?) -> Unit = { _, sel ->
        apply()
        val name = handler?.selectedAudioDevice?.let { label(it) } ?: sel?.let { label(it) } ?: ""
        if (name != lastName) { if (lastName.isNotEmpty()) IkLog.add("wyjście dźwięku: $lastName → ${name.ifEmpty { "brak" }}"); lastName = name }
        emit()
    }

    fun attach(room: Room) {
        detach()
        val h = room.audioSwitchHandler ?: return
        handler = h
        lastName = h.selectedAudioDevice?.let { label(it) } ?: ""
        h.registerAudioDeviceChangeListener(onChange)
        apply()
    }

    fun detach() {
        handler?.unregisterAudioDeviceChangeListener(onChange)
        handler = null
    }

    private fun kind(d: AudioDevice) = when (d) {
        is AudioDevice.BluetoothHeadset -> "bluetooth"
        is AudioDevice.WiredHeadset -> "wired"
        is AudioDevice.Earpiece -> "earpiece"
        is AudioDevice.Speakerphone -> "speaker"
        else -> "other"
    }

    private fun label(d: AudioDevice) = when (d) {
        is AudioDevice.BluetoothHeadset -> d.name.takeIf { it.isNotBlank() && it != "Bluetooth" }?.let { "$it (Bluetooth)" } ?: "Słuchawki Bluetooth"
        is AudioDevice.WiredHeadset -> "Słuchawki przewodowe"
        is AudioDevice.Earpiece -> "Słuchawka przy uchu"
        is AudioDevice.Speakerphone -> "Głośnik telefonu"
        else -> d.name
    }

    /** Wybiera zapamiętane urządzenie (albo pierwsze z listy przy „automatycznie” – kolejność ustala LiveKit: Bluetooth, przewodowe, głośnik). */
    fun apply() {
        val h = handler ?: return
        val list = h.availableAudioDevices
        val want = IkPrefs.route
        val target = (if (want == "auto") null else list.firstOrNull { kind(it) == want }) ?: list.firstOrNull() ?: return
        if (h.selectedAudioDevice != target) h.selectDevice(target)
    }

    fun set(route: String) {
        IkPrefs.route = if (route in listOf("speaker", "earpiece", "wired", "bluetooth")) route else "auto"
        apply()
    }

    fun state(): JSObject {
        val h = handler
        val devs = JSArray()
        h?.availableAudioDevices?.forEach { devs.put(JSObject().put("id", kind(it)).put("name", label(it))) }
        val sel = h?.selectedAudioDevice
        return JSObject().put("platform", "android").put("devices", devs).put("route", IkPrefs.route)
            .put("current", sel?.let { kind(it) } ?: "").put("currentName", sel?.let { label(it) } ?: "")
            .put("connected", h != null)
    }

    private fun emit() { IkEngine.listener?.onEvent("devices", state()) }
}
