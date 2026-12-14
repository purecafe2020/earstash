package com.lnjianlong.earstash

import com.ryanheise.audioservice.AudioServiceActivity

// audio_service requires the activity to provide its shared/cached
// FlutterEngine (see audio_service README "Custom Android activity").
// A plain FlutterActivity makes AudioService.init() throw
// "wrong or has not provided the correct FlutterEngine" on Android,
// which previously bricked startup on the splash screen.
class MainActivity : AudioServiceActivity()
