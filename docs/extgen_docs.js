/**
 * @function_partial __airplay_get_platform
 * @returns {String}
 * @function_end
 */

/**
 * @function_partial __airplay_is_supported
 * @returns {Bool}
 * @function_end
 */

/**
 * @function_partial __airplay_start
 * @param {String} options
 * @param {Function} on_event
 * @returns {Real}
 * @function_end
 */

/**
 * @function_partial __airplay_command
 * @param {Real} request
 * @param {String} name
 * @param {String} data
 * @returns {Real}
 * @function_end
 */

/**
 * @function_partial __airplay_stop
 * @returns {Real}
 * @function_end
 */

/**
 * @function_partial __airplay_submit
 * @param {Real} width
 * @param {Real} height
 * @param {Real} fit
 * @returns {Real}
 * @function_end
 */

/**
 * @enum_partial AirplayError
 * @member Ok
 * @member NotInitialized
 * @member NotSupported
 * @member InvalidArgument
 * @member AlreadyInitialized
 * @member NotConnected
 * @member Busy
 * @member Cancelled
 * @member DeviceNotFound
 * @member TooLarge
 * @member Timeout
 * @member NetworkError
 * @member MediaError
 * @member NoMedia
 * @member PlatformMissing
 * @member ReceiverError
 * @member SdkError
 * @enum_end
 */

/**
 * @enum_partial AirplayState
 * @member NotReady
 * @member NoDevices
 * @member Available
 * @member Connecting
 * @member Connected
 * @member Suspended
 * @enum_end
 */

/**
 * @enum_partial AirplayEvent
 * @member StateChanged
 * @member DevicesChanged
 * @member SessionStarted
 * @member SessionResumed
 * @member SessionSuspended
 * @member SessionEnded
 * @member SessionFailed
 * @member MessageReceived
 * @member MediaStatus
 * @member VolumeChanged
 * @member ScreenConnected
 * @member ScreenDisconnected
 * @enum_end
 */

/**
 * @enum_partial AirplayMedia
 * @member None
 * @member Loading
 * @member Playing
 * @member Paused
 * @member Buffering
 * @member Ended
 * @member Failed
 * @enum_end
 */

/**
 * @enum_partial AirplayFeature
 * @member Picker
 * @member DeviceList
 * @member Messages
 * @member Screen
 * @member Media
 * @member Volume
 * @member Resume
 * @enum_end
 */

