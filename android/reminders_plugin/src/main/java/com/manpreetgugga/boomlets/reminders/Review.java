package com.manpreetgugga.boomlets.reminders;

import android.app.Activity;

import com.google.android.play.core.review.ReviewInfo;
import com.google.android.play.core.review.ReviewManager;
import com.google.android.play.core.review.ReviewManagerFactory;

/**
 * Google Play's in-app review sheet. Kept in its own class so the plugin
 * never touches the Play review library unless a review is asked for (and a
 * missing library fails here, inside the caller's try, not when the plugin
 * loads). Play decides whether the sheet actually shows: it has a quota per
 * player and shows nothing on installs that did not come from Play.
 */
final class Review {
    private Review() {
    }

    /** Must run on the UI thread. */
    static void request(Activity activity) {
        ReviewManager manager = ReviewManagerFactory.create(activity);
        manager.requestReviewFlow().addOnCompleteListener(task -> {
            if (!task.isSuccessful()) {
                return;
            }
            ReviewInfo info = task.getResult();
            if (info != null && !activity.isFinishing()) {
                manager.launchReviewFlow(activity, info);
            }
        });
    }
}
