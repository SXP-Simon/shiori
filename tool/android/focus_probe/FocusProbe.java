package test.shiori.focusprobe;

import android.app.Activity;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.util.Log;

/** Silent focus owner for a disposable SDK emulator. No player or audio track. */
public final class FocusProbe extends Activity {
    private String session;
    private AudioManager audio;
    private AudioFocusRequest request;

    private void event(String name, int value) {
        Log.i("ShioriFocusProbe", session + " " + name + "=" + value);
    }

    @Override
    protected void onResume() {
        super.onResume();
        session = getIntent().getStringExtra("session");
        if (session == null || !session.matches("[0-9a-f]{16}")) {
            finish();
            return;
        }
        audio = getSystemService(AudioManager.class);
        request = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(new AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build())
                // Deliver ducking as a callback instead of silently lowering volume.
                .setWillPauseWhenDucked(true)
                .setOnAudioFocusChangeListener(value -> event("change", value))
                .build();
        event("request", audio.requestAudioFocus(request));
    }

    @Override
    protected void onPause() {
        if (request != null) {
            event("release", audio.abandonAudioFocusRequest(request));
            request = null;
        }
        super.onPause();
    }
}
