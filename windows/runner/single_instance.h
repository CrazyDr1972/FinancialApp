#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>

// One running app per user: the close button only hides the window, so
// starting the program again must bring that one back.

// Whether another instance is already running. If so, it has been asked to
// show its window and this process must exit.
bool HandOverToRunningInstance();

// Lets later instances find this window.
void MarkInstanceWindow(HWND window);

// Shows |window| if |message| is a later instance asking for it.
bool HandleShowRequest(HWND window, UINT message);

#endif  // RUNNER_SINGLE_INSTANCE_H_
