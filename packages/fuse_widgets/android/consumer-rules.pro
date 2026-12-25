# Glance creates the action of a button by name, and does not keep its
# constructor. Without it, the buttons of a release build do nothing.
-keep class * implements androidx.glance.appwidget.action.ActionCallback { <init>(); }
