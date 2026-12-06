package pl.interkom.audio

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/**
 * Dziennik połączenia: rozłączenia, ponowne łączenie, zmiana sieci i urządzenia dźwięku.
 * Zdarzenia czekają w telefonie i idą do serwera przy najbliższym zgłoszeniu (/api/native/beat) – także te
 * sprzed zerwania połączenia. Serwer zapisuje je w swoim dzienniku z imieniem osoby.
 */
object IkLog {
    private const val MAX = 40 // zapytanie do serwera ma limit rozmiaru
    private val queue = ArrayDeque<JSONObject>()
    private var started = false
    private var lastNet = ""
    private val device = "Android ${Build.VERSION.RELEASE}, ${Build.MODEL}"

    @Synchronized fun add(m: String) {
        Log.i("IkAudio", m)
        queue.addLast(JSONObject().put("ts", System.currentTimeMillis()).put("m", m.take(200)).put("dev", device))
        while (queue.size > MAX) queue.removeFirst()
    }

    @Synchronized fun take(): JSONArray { val a = JSONArray(); queue.forEach { a.put(it) }; queue.clear(); return a }

    /** Nie udało się wysłać – zdarzenia wracają na początek kolejki. */
    @Synchronized fun putBack(a: JSONArray) {
        for (i in a.length() - 1 downTo 0) queue.addFirst(a.getJSONObject(i))
        while (queue.size > MAX) queue.removeFirst()
    }

    @Synchronized fun start(ctx: Context) {
        if (started) return
        started = true
        val cm = ctx.getSystemService(ConnectivityManager::class.java) ?: return
        try {
            cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(n: Network, c: NetworkCapabilities) = net(when {
                    c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "Wi-Fi"
                    c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "dane komórkowe"
                    c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "kabel"
                    else -> "inna"
                })
                override fun onLost(n: Network) = net("brak połączenia z siecią")
            })
        } catch (t: Throwable) { Log.w("IkAudio", "obserwacja sieci", t) }
    }

    @Synchronized private fun net(d: String) {
        if (d == lastNet) return
        lastNet = d
        add("sieć: $d")
    }
}
