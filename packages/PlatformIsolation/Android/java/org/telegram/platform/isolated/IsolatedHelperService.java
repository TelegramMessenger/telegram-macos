package org.telegram.platform.isolated;

import android.app.Service;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.Process;
import android.os.RemoteException;
import java.util.concurrent.atomic.AtomicBoolean;

public abstract class IsolatedHelperService extends Service {
    static final int CHANNEL = IBinder.FIRST_CALL_TRANSACTION;
    private final AtomicBoolean serves = new AtomicBoolean();

    @Override
    public IBinder onBind(Intent intent) {
        return new Binder() {
            @Override
            protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
                if (code != CHANNEL) return super.onTransact(code, data, reply, flags);
                IBinder app = data.readStrongBinder();
                if (app == null || serves.getAndSet(true)) return false;
                new Thread(() -> serve(app), "IsolatedHelper").start();
                return true;
            }
        };
    }

    @Override
    public boolean onUnbind(Intent intent) {
        Process.killProcess(Process.myPid());
        return false;
    }

    private void serve(IBinder app) {
        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
            ParcelFileDescriptor channel = app.transact(CHANNEL, data, reply, 0) ? reply.readFileDescriptor() : null;
            if (channel != null) {
                System.loadLibrary(getClass().getSimpleName());
                run(channel.detachFd());
            }
        } catch (RemoteException | RuntimeException | LinkageError ignored) {
        } finally {
            Process.killProcess(Process.myPid());
        }
    }

    private static native void run(int channel);
}
