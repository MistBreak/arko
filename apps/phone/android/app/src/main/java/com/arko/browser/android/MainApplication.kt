package com.arko.browser.android

import android.app.Application
import android.content.res.Configuration
import com.arko.phone.AppForeground
import com.arko.phone.PhoneLab
import com.arko.phone.PhoneSync
import com.arko.phone.SyncOffer
import com.arko.phone.UpgradeGate
import com.arko.sync.SyncController
import com.arko.sync.SyncControllerOwner
import com.facebook.react.PackageList
import com.facebook.react.ReactApplication
import com.facebook.react.ReactHost
import com.facebook.react.ReactNativeApplicationEntryPoint.loadReactNative
import com.facebook.react.common.ReleaseLevel
import com.facebook.react.defaults.DefaultNewArchitectureEntryPoint
import expo.modules.ApplicationLifecycleDispatcher
import expo.modules.ExpoReactHostFactory

class MainApplication : Application(), ReactApplication, SyncControllerOwner {
    override val syncController: SyncController
        get() = PhoneSync.controller(this)

    override val isSyncReady: Boolean
        get() = SyncOffer.isOffered && !UpgradeGate.pending(this)

    override val reactHost: ReactHost by lazy {
        ExpoReactHostFactory.getDefaultReactHost(context = applicationContext, packageList = PackageList(this).packages)
    }

    override fun onCreate() {
        super.onCreate()
        AppForeground.install(this)
        DefaultNewArchitectureEntryPoint.releaseLevel = runCatching {
            ReleaseLevel.valueOf(BuildConfig.REACT_NATIVE_RELEASE_LEVEL.uppercase())
        }.getOrDefault(ReleaseLevel.STABLE)
        if (PhoneLab.isOn) {
            android.util.Log.i("PAGELAB", "PAGELAB build ${getString(R.string.arko_build_commit)} dirty: ${getString(R.string.arko_build_dirty)} from the ${getString(R.string.arko_build_source)}; native ${getString(R.string.arko_build_native)}")
        }
        UpgradeGate.install(this)
        SyncOffer.retireBackground(this)
        LabNetworkLog.install(this)
        loadReactNative(this)
        ApplicationLifecycleDispatcher.onApplicationCreate(this)
        SystemExport.start(this)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        ApplicationLifecycleDispatcher.onConfigurationChanged(this, newConfig)
        SystemExport.configurationChanged(this, newConfig.uiMode)
    }
}
