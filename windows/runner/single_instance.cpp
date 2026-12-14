#include "single_instance.h"

namespace {

// Debug builds are kept apart, so `flutter run` works while the installed app
// runs in the background.
#ifdef _DEBUG
#define INSTANCE_NAME L"FinancialApp.SingleInstance.Debug"
#else
#define INSTANCE_NAME L"FinancialApp.SingleInstance"
#endif

UINT ShowMessage() {
  static const UINT message = ::RegisterWindowMessageW(INSTANCE_NAME L".Show");
  return message;
}

BOOL CALLBACK FindMarkedWindow(HWND window, LPARAM result) {
  if (::GetPropW(window, INSTANCE_NAME) == nullptr) {
    return TRUE;
  }
  *reinterpret_cast<HWND*>(result) = window;
  return FALSE;
}

}  // namespace

bool HandOverToRunningInstance() {
  // Held until the process ends.
  HANDLE mutex = ::CreateMutexW(nullptr, FALSE, L"Local\\" INSTANCE_NAME);
  if (mutex == nullptr || ::GetLastError() != ERROR_ALREADY_EXISTS) {
    return false;
  }
  // The other instance may still be creating its window.
  for (int attempt = 0; attempt < 50; ++attempt) {
    HWND window = nullptr;
    ::EnumWindows(FindMarkedWindow, reinterpret_cast<LPARAM>(&window));
    if (window != nullptr) {
      DWORD process = 0;
      ::GetWindowThreadProcessId(window, &process);
      // This process was just started by the user, so it may pass on the
      // right to come to the front.
      ::AllowSetForegroundWindow(process);
      ::PostMessageW(window, ShowMessage(), 0, 0);
      break;
    }
    ::Sleep(100);
  }
  return true;
}

void MarkInstanceWindow(HWND window) {
  ::SetPropW(window, INSTANCE_NAME, reinterpret_cast<HANDLE>(1));
}

bool HandleShowRequest(HWND window, UINT message) {
  if (message != ShowMessage()) {
    return false;
  }
  // SW_SHOW keeps a hidden window maximized if it was.
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
  return true;
}
