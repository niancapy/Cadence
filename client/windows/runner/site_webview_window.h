#pragma once

#include <windows.h>
#include <flutter/binary_messenger.h>

void RegisterSiteWebView(HWND owner, flutter::BinaryMessenger* messenger);
