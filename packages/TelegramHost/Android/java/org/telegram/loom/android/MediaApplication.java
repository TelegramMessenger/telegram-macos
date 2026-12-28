package org.telegram.loom.android;

import android.app.Application;
import org.telegram.platform.isolated.IsolatedServiceConnection;

public final class MediaApplication extends Application {
    @Override public void onCreate() {
        super.onCreate();
        // Isolated helper processes must not initialize the client or cache its context.
        if (getProcessName().equals(getApplicationInfo().processName)) {
            System.loadLibrary("MediaContext");
            remember(IsolatedServiceConnection.class);
        }
    }
    private int pickFiles(String folder, String types, boolean multiple) {
        return FilePickerActivity.pick(this, folder, types, multiple);
    }

    private native void remember(Class<?> connection);
}
