package com.android.installreferrer.api;

/** Yalnız testlər üçün: `installreferrer` kitabxanasındakı sinfin eyni adlı getter-ləri olan əvəzi. */
public final class ReferrerDetails {
    private final String referrer;
    private final long clickAt;
    private final long installAt;

    public ReferrerDetails(String referrer, long clickAt, long installAt) {
        this.referrer = referrer;
        this.clickAt = clickAt;
        this.installAt = installAt;
    }

    public String getInstallReferrer() {
        return referrer;
    }

    public long getReferrerClickTimestampSeconds() {
        return clickAt;
    }

    public long getInstallBeginTimestampSeconds() {
        return installAt;
    }
}
