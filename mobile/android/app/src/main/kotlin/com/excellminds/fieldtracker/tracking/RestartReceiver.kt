package com.excellminds.fieldtracker.tracking

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Continues an active session after the phone restarts or the app is updated. */
class RestartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            return
        }
        // Creating the tracker records what happened; see Tracker.reconcile.
        Tracker.get(context).resumeIfActive()
    }
}
