package com.spcmn.flacmn_audio

import android.app.PendingIntent
import android.content.Intent
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

/** Keeps the app playing in the background, with the lock screen's and notification's controls, headset buttons and
 *  Bluetooth's, all through a MediaSession on the app's one [Player]. Started when something plays. */
class PlaybackService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val player = Player.shared?.exo ?: return
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        val s = MediaSession.Builder(this, player).apply { if (open != null) setSessionActivity(open) }.build()
        session = s
        // Media3 posts the playing notification (and with it the shade's and lock screen's controls, and the
        // foreground state that keeps playing in the background) only for a session added to the service. A
        // controller connecting would add it; nothing in the app connects one, so it's added here (seen on a Pixel 2
        // XL, Android 11, 2026-11-30: playing, but shown nowhere outside the app).
        addSession(s)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        val p = session?.player
        if (p == null || !p.playWhenReady || p.mediaItemCount == 0) stopSelf()   // swiped away while paused
    }

    override fun onDestroy() {
        session?.release()
        session = null
        super.onDestroy()
    }
}
