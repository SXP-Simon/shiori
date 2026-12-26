#ifndef RUNNER_ANILIST_CREDENTIALS_H_
#define RUNNER_ANILIST_CREDENTIALS_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

std::unique_ptr<flutter::MethodChannel<>> CreateAniListCredentialsChannel(
    flutter::BinaryMessenger* messenger);

#endif  // RUNNER_ANILIST_CREDENTIALS_H_
