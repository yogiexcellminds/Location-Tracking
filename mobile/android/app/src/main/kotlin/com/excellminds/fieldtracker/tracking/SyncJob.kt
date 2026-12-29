package com.excellminds.fieldtracker.tracking

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import kotlin.concurrent.thread

/** Uploads what is left when tracking is off, as soon as Android sees a network. */
class SyncJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        thread(name = "sync-job") {
            val tracker = Tracker.get(this)
            val results = listOf(tracker.sync(), tracker.uploadExtras())
            jobFinished(params, SyncResult.RETRY in results)
        }
        return true
    }

    /** Android ended the job early. Unacknowledged records are still queued, so try again. */
    override fun onStopJob(params: JobParameters): Boolean = true

    companion object {
        private const val ID = 1

        fun schedule(context: Context) {
            val job = JobInfo.Builder(ID, ComponentName(context, SyncJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setBackoffCriteria(30_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
                .setPersisted(true)
                .build()
            context.getSystemService(JobScheduler::class.java).schedule(job)
        }
    }
}
