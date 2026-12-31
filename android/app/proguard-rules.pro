# Suppress R8 warnings for unused optional ML Kit text recognition script modules.
# This app uses TextRecognitionScript.latin only.
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions

# Keep reflectively instantiated constructors stripped by R8 full mode in older
# transitive AndroidX/Firebase/ML Kit AARs:
# - androidx.room:room-runtime:2.2.5 omits `<init>()`, crashing WorkDatabase_Impl at startup.
-keep class * extends androidx.room.RoomDatabase {
    <init>();
}
# - com.google.firebase:firebase-components:16.1.0 omits `<init>()`, breaking
#   ML Kit DigitalInkRecognitionRegistrar registration -> RemoteModelManager NPE.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
}
# - androidx.work.Worker / InputMerger constructors for reflective WorkManager dispatch.
-keep class * extends androidx.work.Worker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
-keep class * extends androidx.work.InputMerger {
    public <init>();
}

# Prevent R8 horizontal class merging of ML Kit Digital Ink's internal Random
# subclasses (zzagk / zzagl). Merging them causes setSeed() invoked from
# Random.<init>() to dispatch on an uninitialized synthetic $r8$classId field,
# throwing UnsupportedOperationException("Setting the seed on the shared Random
# object is not permitted") during Digital Ink initialization.
-keep class com.google.android.gms.internal.mlkit_vision_digital_ink.zzagk { *; }
-keep class com.google.android.gms.internal.mlkit_vision_digital_ink.zzagl { *; }
