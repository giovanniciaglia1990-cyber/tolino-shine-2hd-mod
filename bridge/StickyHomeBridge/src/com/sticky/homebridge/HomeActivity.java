package com.sticky.homebridge;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import java.io.File;
import java.io.FileOutputStream;

public class HomeActivity extends Activity {
    private static final String KOREADER_PKG = "org.koreader.launcher";

    private void writeTrigger() {
        String[] paths = new String[] {
            new File(Environment.getExternalStorageDirectory(), "koreader/settings/.stickyhome_trigger").getAbsolutePath(),
            "/sdcard/koreader/settings/.stickyhome_trigger",
            "/storage/sdcard1/koreader/settings/.stickyhome_trigger",
            "/mnt/media_rw/sdcard1/koreader/settings/.stickyhome_trigger"
        };
        byte[] payload = String.valueOf(System.currentTimeMillis()).getBytes();
        for (String p : paths) {
            try {
                File f = new File(p);
                File parent = f.getParentFile();
                if (parent != null && parent.exists()) {
                    FileOutputStream fos = new FileOutputStream(f);
                    fos.write(payload);
                    fos.flush();
                    fos.close();
                    return;
                }
            } catch (Throwable ignored) {
            }
        }
    }

    private void launchKoreaderDelayed() {
        writeTrigger();
        // Attende 400ms cosi' se l'utente ha appena cliccato Exit in KOReader il vecchio processo si chiude pulitamente
        new Handler(Looper.getMainLooper()).postDelayed(new Runnable() {
            @Override
            public void run() {
                try {
                    Intent intent = getPackageManager().getLaunchIntentForPackage(KOREADER_PKG);
                    if (intent != null) {
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT);
                        startActivity(intent);
                    }
                } catch (Throwable ignored) {
                }
                finish();
            }
        }, 400);
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        launchKoreaderDelayed();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        launchKoreaderDelayed();
    }
}
