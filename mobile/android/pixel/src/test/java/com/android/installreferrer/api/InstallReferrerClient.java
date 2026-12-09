package com.android.installreferrer.api;

import android.content.Context;
import android.os.RemoteException;

/**
 * Yalnız testlər üçün: `installreferrer` kitabxanasındakı sinfin eyni adlı və eyni imzalı əvəzi. SDK onu refleksiya ilə
 * çağırır; real kitabxana asılılıq kimi əlavə olunmayıb. Susmaya görə Play dərhal `OK` cavabı verir, amma referrer yoxdur
 * (`next == null`): oxuma heç nə qaytarmır və AppInstall referrer-siz gedir.
 */
public abstract class InstallReferrerClient {
    /** Növbəti oxumanın nəticəsi; null olarsa `getInstallReferrer` null qaytarır. */
    public static volatile ReferrerDetails next;

    /** `onInstallReferrerSetupFinished`-ə verilən kod (0 = OK). */
    public static volatile int responseCode = 0;

    /** Geri çağırış: 0 — `startConnection` içində dərhal; müsbət — başqa axında bu qədər ms sonra; mənfi — heç vaxt. */
    public static volatile long callbackDelayMs = 0;

    /** `getInstallReferrer` istisna atsın (Play ilə əlaqə qırılıb). */
    public static volatile boolean failDetails = false;

    /** `startConnection` özü istisna atsın (xidmətə bağlanmaq qadağandır). */
    public static volatile boolean failStart = false;

    /** Quraşdırma bitməzdən əvvəl `onInstallReferrerServiceDisconnected` da çağırılsın. */
    public static volatile boolean disconnectFirst = false;

    /** Gələcək versiyanın primitiv qaytaran metodları da çağırılsın; nəticələr aşağıda. */
    public static volatile boolean callFutureMethods = false;
    public static volatile Boolean futureBoolean;
    public static volatile Long futureLong;

    /** `startConnection`-ın çağırıldığı axın (oxumanın getdiyi axın yoxlanılsın deyə). */
    public static volatile Thread lastThread;

    /** Açılan və bağlanan bağlantıların sayı. */
    public static volatile int connections;
    public static volatile int ended;

    public static void reset() {
        next = null;
        responseCode = 0;
        callbackDelayMs = 0;
        failDetails = false;
        failStart = false;
        disconnectFirst = false;
        callFutureMethods = false;
        futureBoolean = null;
        futureLong = null;
        lastThread = null;
        connections = 0;
        ended = 0;
    }

    public static Builder newBuilder(Context context) {
        return new Builder(context);
    }

    public abstract void startConnection(InstallReferrerStateListener listener);

    public abstract void endConnection();

    public abstract boolean isReady();

    public abstract ReferrerDetails getInstallReferrer() throws RemoteException;

    public static final class Builder {
        private final Context context;

        private Builder(Context context) {
            this.context = context;
        }

        public InstallReferrerClient build() {
            if (context == null) throw new IllegalArgumentException("context");
            return new Impl();
        }
    }

    private static final class Impl extends InstallReferrerClient {
        private volatile boolean ready;

        @Override
        public void startConnection(InstallReferrerStateListener listener) {
            lastThread = Thread.currentThread();
            connections++;
            if (failStart) throw new SecurityException("binding to the Play Store service is not allowed");
            final long delay = callbackDelayMs;
            final int code = responseCode;
            if (disconnectFirst) listener.onInstallReferrerServiceDisconnected();
            if (callFutureMethods) {
                futureBoolean = listener.onFutureBooleanMethod();
                futureLong = listener.onFutureLongMethod();
            }
            if (delay < 0) return;
            if (delay == 0) {
                ready = code == 0;
                listener.onInstallReferrerSetupFinished(code);
                return;
            }
            // Real kitabxana geri çağırışı başqa axından (əsas axın) verir.
            Thread thread = new Thread(() -> {
                try {
                    Thread.sleep(delay);
                } catch (InterruptedException ignored) {
                    return;
                }
                ready = code == 0;
                listener.onInstallReferrerSetupFinished(code);
            }, "fake-play-referrer");
            thread.setDaemon(true);
            thread.start();
        }

        @Override
        public void endConnection() {
            ended++;
            ready = false;
        }

        @Override
        public boolean isReady() {
            return ready;
        }

        @Override
        public ReferrerDetails getInstallReferrer() throws RemoteException {
            if (failDetails) throw new RemoteException("Play Store is not reachable");
            return next;
        }
    }
}
