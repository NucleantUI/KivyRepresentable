//
//  KivyFrames+Other.swift
//  KivyRepresentable
//
//  Linux, Android, Windows and the browser: Kivy's frames go to the view by
//  readback (KivyFrames+Readback.swift), which works on every Vulkan device.
//  A GPU-to-GPU hand-over of their own (a dma-buf, an AHardwareBuffer)
//  replaces it here when one is written.
//

#if !os(macOS) && !os(iOS)
/// Where Kivy presents on this platform.
typealias KivyFrames = KivyReadbackFrames
#endif
