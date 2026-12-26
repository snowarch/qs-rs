#!/bin/sh
# Runs "$@" under KDE's platform theme, whose icon loader is the one that dies; without it the test only checks arrival.
QT_QPA_PLATFORMTHEME=kde exec "$@"
