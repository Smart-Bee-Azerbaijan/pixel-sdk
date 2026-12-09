# Reklam ID-si (GAID) Google kitabxanasından refleksiya ilə oxunur (asılılıq kimi əlavə olunmayıb).
# play-services-ads-identifier öz consumer qaydalarını gətirmir, ona görə kiçildilən (R8) tətbiqdə bu sinif və
# metodlar adları ilə qalmalıdır. Kitabxana tətbiqdə yoxdursa qaydalar heç nəyə təsir etmir.
-keep class com.google.android.gms.ads.identifier.AdvertisingIdClient {
    public static com.google.android.gms.ads.identifier.AdvertisingIdClient$Info getAdvertisingIdInfo(android.content.Context);
}
-keep class com.google.android.gms.ads.identifier.AdvertisingIdClient$Info {
    public java.lang.String getId();
    public boolean isLimitAdTrackingEnabled();
}

# Play install referrer (PROTOCOL.md 10.2) da refleksiya ilə oxunur: kitabxana (installreferrer) tətbiqdə varsa bu siniflər
# və metodlar adları ilə qalmalıdır; dinləyici interfeysi Proxy ilə qurulur. Kitabxana yoxdursa qaydalar heç nəyə təsir etmir.
-keep class com.android.installreferrer.api.InstallReferrerClient {
    public static com.android.installreferrer.api.InstallReferrerClient$Builder newBuilder(android.content.Context);
    public abstract void startConnection(com.android.installreferrer.api.InstallReferrerStateListener);
    public abstract void endConnection();
    public abstract com.android.installreferrer.api.ReferrerDetails getInstallReferrer();
}
-keep class com.android.installreferrer.api.InstallReferrerClient$Builder {
    public com.android.installreferrer.api.InstallReferrerClient build();
}
-keep interface com.android.installreferrer.api.InstallReferrerStateListener { *; }
-keep class com.android.installreferrer.api.ReferrerDetails {
    public java.lang.String getInstallReferrer();
    public long getReferrerClickTimestampSeconds();
    public long getInstallBeginTimestampSeconds();
}
