/* SPDX-License-Identifier: MIT
 *
 * Copyright (C) 2017-2025 WireGuard LLC. All Rights Reserved.
 */

package device

const (
	QueueStagedSize            = 128
	QueueOutboundSize          = 1024
	QueueInboundSize           = 1024
	QueueHandshakeSize         = 1024
	MaxSegmentSize             = 2048 - 32 // largest possible UDP datagram
)

// Infinite memory growth quickly oom-kills processes on small devices
// Allow fine tuning on such systems.
var PreallocatedBuffersPerPool uint32 = 4096 // bounded, like the Android profile
