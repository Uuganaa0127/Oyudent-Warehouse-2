#ifndef RUNNER_SCANNER_H_
#define RUNNER_SCANNER_H_

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

using ScannerChannel = flutter::MethodChannel<flutter::EncodableValue>;

std::unique_ptr<ScannerChannel> RegisterScanner(
    flutter::BinaryMessenger* messenger);

#endif  // RUNNER_SCANNER_H_
