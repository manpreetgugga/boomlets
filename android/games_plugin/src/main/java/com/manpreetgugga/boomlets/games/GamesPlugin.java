package com.manpreetgugga.boomlets.games;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.util.Log;
import android.view.View;

import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.games.AnnotatedData;
import com.google.android.gms.games.PlayGames;
import com.google.android.gms.games.PlayGamesSdk;
import com.google.android.gms.games.SnapshotsClient;
import com.google.android.gms.games.snapshot.Snapshot;
import com.google.android.gms.games.snapshot.SnapshotMetadata;
import com.google.android.gms.games.snapshot.SnapshotMetadataBuffer;
import com.google.android.gms.games.snapshot.SnapshotMetadataChange;
import com.google.android.gms.tasks.Task;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * Google Play Games for Boomlets: sign-in, achievements and the progress kept
 * in a saved game (core/PlayGames.gd talks to this as the "BoomletsGames"
 * singleton). Only builds with a Play Games project id include this plugin
 * (addons/boomlets_games/export_plugin.gd); without it the game never sees the
 * singleton and hides Play Games.
 *
 * The saved game holds one line of text, the progress code (core/CloudSave.gd).
 * It is never written over blindly: the game says which copy it last saw (the
 * check after the code's last '.'), and when the cloud holds a different one,
 * written by another phone since, the game gets that copy back instead to
 * merge in. A conflict Play Games reports (two phones wrote while one was
 * offline) is settled for the server's copy, which then goes through the same
 * test; this phone's own progress is never lost by that, it is still in the
 * game's save.
 *
 * Everything that touches Play Games runs on the main thread; the answers go
 * to the game as signals on its own thread.
 */
public class GamesPlugin extends GodotPlugin {
    private static final String TAG = "BoomletsGames";
    private static final String SAVE_NAME = "boomlets-progress";
    private static final int SHOW_ACHIEVEMENTS = 9102;
    /** Play Games' "the player signed out in its screens" result. */
    private static final int RESULT_RECONNECT_REQUIRED = 10001;
    private static final int MAX_ROUNDS = 3;
    private static final int MAX_CODE = 200_000;
    /** Play Games ids are letters, digits, '-' and '_'. */
    private static final Pattern ID = Pattern.compile("[A-Za-z0-9_-]{4,64}");

    private volatile boolean ready = false;
    private volatile boolean signedIn = false;
    private volatile String player = "";
    /** One saved-game open at a time: Play Games refuses a second. */
    private boolean busy = false;
    /** Achievements Google has confirmed, is being sent, or are waiting to go
     *  again (offline), this run. Touched on the main thread only. */
    private final Set<String> unlocked = new HashSet<>();
    private final Set<String> unlocking = new HashSet<>();
    private final Set<String> waiting = new HashSet<>();
    private boolean listening = false;

    /** Sends the waiting unlocks when the phone has a working connection again. */
    private final ConnectivityManager.NetworkCallback online = new ConnectivityManager.NetworkCallback() {
        @Override
        public void onCapabilitiesChanged(Network network, NetworkCapabilities caps) {
            if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) {
                runOnUiThread(() -> {
                    if (!waiting.isEmpty()) {
                        unlockWaiting();
                    }
                });
            }
        }
    };

    private interface Opened {
        void done(Snapshot snapshot);
    }

    public GamesPlugin(Godot godot) {
        super(godot);
    }

    @Override
    public String getPluginName() {
        return "BoomletsGames";
    }

    @Override
    public Set<SignalInfo> getPluginSignals() {
        Set<SignalInfo> signals = new HashSet<>();
        // ok, the player's Play Games name.
        signals.add(new SignalInfo("signed_in", Boolean.class, String.class));
        // ok (false: couldn't tell), the code in the cloud ("" for none).
        signals.add(new SignalInfo("loaded", Boolean.class, String.class));
        // ok (written), changed (not written: the cloud holds another copy,
        // which is the code).
        signals.add(new SignalInfo("saved", Boolean.class, Boolean.class, String.class));
        // A Play Games screen that couldn't open: "achievements".
        signals.add(new SignalInfo("show_failed", String.class));
        // Test builds: the saved game deleted (or there was none).
        signals.add(new SignalInfo("deleted", Boolean.class));
        return signals;
    }

    @Override
    public View onMainCreate(Activity activity) {
        if (activity == null) {
            return null;
        }
        try {
            PlayGamesSdk.initialize(activity);
            ready = true;
        } catch (RuntimeException e) {
            // No Play Games id in the manifest, or Play services too old.
            Log.w(TAG, "Play Games unavailable: " + e);
        }
        try {
            ConnectivityManager cm = activity.getSystemService(ConnectivityManager.class);
            if (cm != null) {
                cm.registerDefaultNetworkCallback(online);
                listening = true;
            }
        } catch (RuntimeException ignored) {
            // No network state: unlocks still go again at the next launch.
        }
        return null;
    }

    @Override
    public void onMainDestroy() {
        Activity a = getActivity();
        if (listening && a != null) {
            try {
                ConnectivityManager cm = a.getSystemService(ConnectivityManager.class);
                if (cm != null) {
                    cm.unregisterNetworkCallback(online);
                }
            } catch (RuntimeException ignored) {
                // Already gone.
            }
            listening = false;
        }
    }

    @Override
    public void onMainActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode == SHOW_ACHIEVEMENTS && resultCode == RESULT_RECONNECT_REQUIRED) {
            // Signed out from inside Play Games' own screen.
            signedIn = false;
            player = "";
            Log.i(TAG, "signed out in the achievements screen");
            emit("signed_in", false, "");
        }
    }

    private void emit(String signal, Object... args) {
        runOnRenderThread(() -> emitSignal(signal, args));
    }

    // --- Sign-in ----------------------------------------------------------------

    /** Whether Play Games could start (an id in the build, Play services there). */
    @UsedByGodot
    public boolean isReady() {
        return ready;
    }

    @UsedByGodot
    public boolean isSignedIn() {
        return signedIn;
    }

    @UsedByGodot
    public String playerName() {
        return player;
    }

    /** At launch: Play Games signs the player in by itself when it can.
     *  Answers with signed_in. */
    @UsedByGodot
    public void start() {
        Activity a = getActivity();
        if (!ready || a == null) {
            emit("signed_in", false, "");
            return;
        }
        runOnUiThread(() -> PlayGames.getGamesSignInClient(a).isAuthenticated().addOnCompleteListener(task ->
                signedInNow(a, task.isSuccessful() && task.getResult().isAuthenticated(), "auto")));
    }

    /** The Sign in button: Play Games' own sign-in. Answers with signed_in. */
    @UsedByGodot
    public void signIn() {
        Activity a = getActivity();
        if (!ready || a == null) {
            emit("signed_in", false, "");
            return;
        }
        runOnUiThread(() -> signInNow(a));
    }

    private void signInNow(Activity a) {
        PlayGames.getGamesSignInClient(a).signIn().addOnCompleteListener(task ->
                signedInNow(a, task.isSuccessful() && task.getResult().isAuthenticated(), "button"));
    }

    private void signedInNow(Activity a, boolean ok, String how) {
        signedIn = ok;
        Log.i(TAG, "sign-in (" + how + "): " + ok);
        if (!ok) {
            player = "";
            emit("signed_in", false, "");
            return;
        }
        PlayGames.getPlayersClient(a).getCurrentPlayer().addOnCompleteListener(task -> {
            String name = "";
            if (task.isSuccessful() && task.getResult() != null) {
                String n = task.getResult().getDisplayName();
                name = n == null ? "" : n;
            }
            player = name;
            emit("signed_in", true, name);
            if (!waiting.isEmpty()) {
                unlockWaiting();
            }
        });
    }

    // --- Achievements -------------------------------------------------------------

    /** Play Games' achievements screen (signs in first when needed). A screen
     *  that can't open answers with show_failed, so a tap never does nothing. */
    @UsedByGodot
    public void showAchievements() {
        Activity a = getActivity();
        if (!ready || a == null) {
            emit("show_failed", "achievements");
            return;
        }
        runOnUiThread(() -> {
            if (!signedIn) {
                signInNow(a);
                return;
            }
            PlayGames.getAchievementsClient(a).getAchievementsIntent().addOnCompleteListener(task -> {
                boolean opened = false;
                try {
                    if (task.isSuccessful() && !a.isFinishing()) {
                        a.startActivityForResult(task.getResult(), SHOW_ACHIEVEMENTS);
                        opened = true;
                    }
                } catch (ActivityNotFoundException | IllegalStateException e) {
                    opened = false;
                }
                Log.i(TAG, "show achievements: " + opened);
                if (!opened) {
                    emit("show_failed", "achievements");
                }
            });
        });
    }

    private static List<String> ids(String csv) {
        List<String> out = new ArrayList<>();
        if (csv == null) {
            return out;
        }
        for (String part : csv.split(",")) {
            String id = part.trim();
            if (ID.matcher(id).matches() && out.size() < 100) {
                out.add(id);
            }
        }
        return out;
    }

    /** Unlocks go straight to Google and wait for its answer. Play Games'
     *  queued unlock() was seen (in No Paddle) to keep one earned offline from
     *  ever arriving, so one that fails waits here and goes again once the
     *  phone is back online; the game also sends every earned achievement
     *  again at each launch. Sending one Google already has does nothing. */
    @UsedByGodot
    public void unlock(String csv) {
        List<String> all = ids(csv);
        runOnUiThread(() -> {
            if (!signedIn) {
                return;
            }
            if (!all.isEmpty()) {
                Log.i(TAG, "unlock " + all.size() + ": " + String.join(",", all));
            }
            for (String id : all) {
                unlockOne(id);
            }
            unlockWaiting();
        });
    }

    private void unlockOne(String id) {
        Activity a = getActivity();
        if (!signedIn || a == null || unlocked.contains(id) || unlocking.contains(id)) {
            return;
        }
        unlocking.add(id);
        PlayGames.getAchievementsClient(a).unlockImmediate(id).addOnCompleteListener(task -> {
            unlocking.remove(id);
            if (task.isSuccessful()) {
                unlocked.add(id);
                waiting.remove(id);
                Log.i(TAG, "unlock " + id + ": ok");
            } else {
                waiting.add(id);
                Exception e = task.getException();
                Log.i(TAG, "unlock " + id + ": failed "
                        + (e instanceof ApiException ? ((ApiException) e).getStatusCode() : e));
            }
        });
    }

    private void unlockWaiting() {
        for (String id : new ArrayList<>(waiting)) {
            unlockOne(id);
        }
    }

    /** Shows hidden achievements whose goal has come into view. */
    @UsedByGodot
    public void reveal(String csv) {
        List<String> all = ids(csv);
        runOnUiThread(() -> {
            Activity a = getActivity();
            if (!signedIn || a == null || all.isEmpty()) {
                return;
            }
            for (String id : all) {
                PlayGames.getAchievementsClient(a).reveal(id);
            }
            Log.i(TAG, "reveal " + all.size() + ": " + String.join(",", all));
        });
    }

    // --- The saved game -------------------------------------------------------------

    /** The check a progress code ends with, "" for no code. */
    private static String sumOf(String code) {
        String text = code == null ? "" : code.trim();
        int dot = text.lastIndexOf('.');
        return text.isEmpty() || dot < 0 ? "" : text.substring(dot + 1);
    }

    /** Opens the saved game, settling any conflict for the server's copy. A
     *  settled conflict can be followed by another, so a few rounds at most;
     *  anything that goes wrong ends in null, and nothing is written. */
    private void openSave(SnapshotsClient snapshots, boolean create, Opened then) {
        Task<SnapshotsClient.DataOrConflict<Snapshot>> opening;
        try {
            opening = snapshots.open(SAVE_NAME, create, SnapshotsClient.RESOLUTION_POLICY_MANUAL);
        } catch (RuntimeException e) {
            then.done(null);
            return;
        }
        opening.addOnCompleteListener(task -> step(snapshots, task, 0, then));
    }

    private void step(SnapshotsClient snapshots, Task<SnapshotsClient.DataOrConflict<Snapshot>> task,
                      int round, Opened then) {
        SnapshotsClient.DataOrConflict<Snapshot> result = null;
        try {
            if (task.isSuccessful()) {
                result = task.getResult();
            }
        } catch (RuntimeException ignored) {
            result = null;
        }
        if (result == null) {
            Exception e = task.getException();
            Log.i(TAG, "open failed: " + (e == null ? "?" : e.getClass().getSimpleName()));
            then.done(null);
            return;
        }
        if (!result.isConflict()) {
            then.done(result.getData());
            return;
        }
        SnapshotsClient.SnapshotConflict conflict = result.getConflict();
        Log.i(TAG, "conflict, round " + round);
        if (conflict == null || round >= MAX_ROUNDS) {
            then.done(null);
            return;
        }
        Task<SnapshotsClient.DataOrConflict<Snapshot>> settling;
        try {
            settling = snapshots.resolveConflict(conflict.getConflictId(), conflict.getSnapshot());
        } catch (RuntimeException e) {
            then.done(null);
            return;
        }
        settling.addOnCompleteListener(next -> step(snapshots, next, round + 1, then));
    }

    /** The saved game's text, null when it can't be read. */
    private static String readCode(Snapshot snapshot) {
        try {
            byte[] bytes = snapshot.getSnapshotContents().readFully();
            return bytes == null ? "" : new String(bytes, StandardCharsets.UTF_8);
        } catch (Exception e) {
            return null;
        }
    }

    /** Reads the cloud's code. Answers with loaded(ok, code): ok false when it
     *  couldn't tell (offline, signed out, busy). A list read from the phone's
     *  cache can't say there is none, so that is a failure too: the game then
     *  never writes over a save it couldn't see. */
    @UsedByGodot
    public void cloudLoad() {
        runOnUiThread(this::loadCode);
    }

    private void loadCode() {
        Activity a = getActivity();
        if (!signedIn || busy || a == null) {
            emit("loaded", false, "");
            return;
        }
        busy = true;
        SnapshotsClient snapshots = PlayGames.getSnapshotsClient(a);
        snapshots.load(true).addOnCompleteListener(listed -> {
            AnnotatedData<SnapshotMetadataBuffer> data = listed.isSuccessful() ? listed.getResult() : null;
            SnapshotMetadataBuffer list = data == null ? null : data.get();
            if (data == null || list == null || data.isStale()) {
                Log.i(TAG, "load: list unavailable (stale " + (data != null && data.isStale()) + ")");
                if (list != null) {
                    list.release();
                }
                busy = false;
                emit("loaded", false, "");
                return;
            }
            boolean found = false;
            boolean pending = false;
            for (SnapshotMetadata meta : list) {
                if (SAVE_NAME.equals(meta.getUniqueName())) {
                    found = true;
                    pending = meta.hasChangePending();
                    break;
                }
            }
            list.release();
            Log.i(TAG, "load: found " + found + " (pending " + pending + ")");
            if (!found) {
                busy = false;
                emit("loaded", true, "");
                return;
            }
            openSave(snapshots, false, snapshot -> {
                String code = snapshot == null ? null : readCode(snapshot);
                if (snapshot != null) {
                    snapshots.discardAndClose(snapshot);
                }
                busy = false;
                Log.i(TAG, "load: read " + (code != null));
                emit("loaded", code != null, code == null ? "" : code);
            });
        });
    }

    /** Writes [code] with [about] as the saved game's description, unless the
     *  cloud holds a copy other than [expect] (the one this phone last saw)
     *  and other than this code: then answers saved(false, true, thatCode)
     *  for the game to merge in and try again. */
    @UsedByGodot
    public void cloudSave(String code, String about, String expect) {
        String text = code == null ? "" : (code.length() > MAX_CODE ? code.substring(0, MAX_CODE) : code);
        String note = about == null ? "" : (about.length() > 100 ? about.substring(0, 100) : about);
        String sum = expect == null ? "" : expect;
        runOnUiThread(() -> saveCode(text, note, sum));
    }

    private void saveCode(String code, String about, String expect) {
        Activity a = getActivity();
        if (!signedIn || busy || a == null || code.isEmpty()) {
            emit("saved", false, false, "");
            return;
        }
        busy = true;
        SnapshotsClient snapshots = PlayGames.getSnapshotsClient(a);
        openSave(snapshots, true, snapshot -> {
            if (snapshot == null) {
                busy = false;
                emit("saved", false, false, "");
                return;
            }
            boolean pending = snapshot.getMetadata() != null && snapshot.getMetadata().hasChangePending();
            String cur = readCode(snapshot);
            String curSum = sumOf(cur);
            if (cur == null || (!curSum.isEmpty() && !curSum.equals(expect) && !curSum.equals(sumOf(code)))) {
                Log.i(TAG, "save held back: " + (cur == null ? "unreadable" : "cloud changed")
                        + " (pending " + pending + ")");
                snapshots.discardAndClose(snapshot);
                busy = false;
                emit("saved", false, cur != null, cur == null ? "" : cur);
                return;
            }
            boolean wrote;
            try {
                wrote = snapshot.getSnapshotContents().writeBytes(code.getBytes(StandardCharsets.UTF_8));
            } catch (RuntimeException e) {
                wrote = false;
            }
            if (!wrote) {
                snapshots.discardAndClose(snapshot);
                busy = false;
                emit("saved", false, false, "");
                return;
            }
            SnapshotMetadataChange change = new SnapshotMetadataChange.Builder().setDescription(about).build();
            snapshots.commitAndClose(snapshot, change).addOnCompleteListener(done -> {
                busy = false;
                boolean ok = done.isSuccessful();
                String left = ok && done.getResult() != null ? String.valueOf(done.getResult().hasChangePending()) : "?";
                Log.i(TAG, "save: " + ok + " (pending before " + pending + ", after " + left + ")");
                emit("saved", ok, false, "");
            });
        });
    }

    /** Test builds only: deletes the saved game on the signed-in account.
     *  Answers with deleted(ok); ok when there was none. */
    @UsedByGodot
    public void cloudDelete() {
        runOnUiThread(() -> {
            Activity a = getActivity();
            if (!signedIn || busy || a == null) {
                emit("deleted", false);
                return;
            }
            busy = true;
            SnapshotsClient snapshots = PlayGames.getSnapshotsClient(a);
            snapshots.load(true).addOnCompleteListener(listed -> {
                AnnotatedData<SnapshotMetadataBuffer> data = listed.isSuccessful() ? listed.getResult() : null;
                SnapshotMetadataBuffer list = data == null ? null : data.get();
                if (data == null || list == null || data.isStale()) {
                    if (list != null) {
                        list.release();
                    }
                    busy = false;
                    emit("deleted", false);
                    return;
                }
                SnapshotMetadata found = null;
                for (SnapshotMetadata meta : list) {
                    if (SAVE_NAME.equals(meta.getUniqueName())) {
                        found = meta.freeze();
                        break;
                    }
                }
                list.release();
                if (found == null) {
                    busy = false;
                    Log.i(TAG, "delete: no saved game");
                    emit("deleted", true);
                    return;
                }
                snapshots.delete(found).addOnCompleteListener(done -> {
                    busy = false;
                    Log.i(TAG, "delete: " + done.isSuccessful());
                    emit("deleted", done.isSuccessful());
                });
            });
        });
    }
}
