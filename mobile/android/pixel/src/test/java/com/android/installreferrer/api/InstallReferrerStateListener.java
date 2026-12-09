package com.android.installreferrer.api;

/**
 * Yalnız testlər üçün: `installreferrer` kitabxanasındakı interfeysin eyni adlı və eyni imzalı əvəzi. Son iki metod real
 * interfeysdə yoxdur: kitabxananın gələcək versiyasının primitiv qaytaran metodlarını təqlid edir (SDK-nın `Proxy`
 * dinləyicisi onlara null yox, susmaya görə dəyər qaytarmalıdır).
 */
public interface InstallReferrerStateListener {
    void onInstallReferrerSetupFinished(int responseCode);

    void onInstallReferrerServiceDisconnected();

    boolean onFutureBooleanMethod();

    long onFutureLongMethod();
}
