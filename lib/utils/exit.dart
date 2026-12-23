import 'dart:ffi';
import 'dart:io';

Never exitApp() {
  if (Platform.isWindows) {
    // flutter_inappwebview hangs due to a Direct3D device being released in a static destructor, so we terminate the process.
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final getCurrentProcess = kernel32
        .lookupFunction<IntPtr Function(), int Function()>('GetCurrentProcess');
    final terminateProcess = kernel32
        .lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>(
          'TerminateProcess',
        );
    terminateProcess(getCurrentProcess(), 0);
  }
  exit(0);
}
