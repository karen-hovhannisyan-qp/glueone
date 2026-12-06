# The Yuwell JNI library calls back into these classes by name.
-keep class ist.com.sdk.** { *; }
-keepclassmembers class ist.com.sdk.** { native <methods>; }
