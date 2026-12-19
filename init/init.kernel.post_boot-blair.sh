#=============================================================================
# Copyright (c) 2021 Qualcomm Technologies, Inc.
# All Rights Reserved.
# Confidential and Proprietary - Qualcomm Technologies, Inc.
#
# Copyright (c) 2012-2013, 2016-2020, The Linux Foundation. All rights reserved.
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions are
# met:
#     * Redistributions of source code must retain the above copyright
#       notice, this list of conditions and the following disclaimer.
#     * Redistributions in binary form must reproduce the above
#       copyright notice, this list of conditions and the following
#       disclaimer in the documentation and/or other materials provided
#       with the distribution.
#     * Neither the name of The Linux Foundation nor the names of its
#       contributors may be used to endorse or promote products derived
#       from this software without specific prior written permission.
#
# THIS SOFTWARE IS PROVIDED "AS IS" AND ANY EXPRESS OR IMPLIED
# WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF
# MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NON-INFRINGEMENT
# ARE DISCLAIMED.  IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS
# BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
# CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
# SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR
# BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY,
# WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE
# OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN
# IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
#=============================================================================

function configure_zram_parameters() {
	typeset ram_gib zRamSizeMB size
	# Round usable KiB up to the RAM tier without promoting exact GiB sizes.
	ram_gib=$(((MemTotal + 1048575) / 1048576))
	if [ "$ram_gib" -le 2 ]; then
		zRamSizeMB=$((ram_gib * 768))
	else
		zRamSizeMB=$((ram_gib * 512))
	fi
	[ "$zRamSizeMB" -le 4096 ] || zRamSizeMB=4096

	if [ -f /sys/block/zram0/disksize ]; then
		# An initialized device may already belong to another swap manager.
		if read -r size < /sys/block/zram0/disksize; then
			[ "$size" = 0 ] || return 0
		elif grep -q '/zram0[[:space:]]' /proc/swaps 2>/dev/null; then
			return
		fi
		if [ -f /sys/block/zram0/use_dedup ]; then
			echo 1 > /sys/block/zram0/use_dedup
		fi
		if ! echo "${zRamSizeMB}M" > /sys/block/zram0/disksize; then
			return
		fi

		# ZRAM may use more memory than it saves if SLAB_STORE_USER
		# debug option is enabled.
		if [ -e /sys/kernel/slab/zs_handle ]; then
			echo 0 > /sys/kernel/slab/zs_handle/store_user
		fi
		if [ -e /sys/kernel/slab/zspage ]; then
			echo 0 > /sys/kernel/slab/zspage/store_user
		fi

		if mkswap /dev/block/zram0; then
			swapon /dev/block/zram0 -p 32758
		fi
	fi
}

# Use the stock read-ahead tier for read-only logical partitions only.
# Leave userdata, snapshots on writable devices and removable storage alone.
function configure_partition_read_ahead() {
	typeset block ro queue current target
	target=128
	[ "$MemTotal" -le 3145728 ] || target=512
	for block in /sys/block/dm-*; do
		[ -r "$block/ro" ] || continue
		read -r ro < "$block/ro" || continue
		[ "$ro" = 1 ] || continue
		queue="$block/queue/read_ahead_kb"
		[ -r "$queue" ] && [ -w "$queue" ] || continue
		read -r current < "$queue" || continue
		case "$current" in
			''|*[!0-9]*) continue ;;
		esac
		[ "$current" -lt "$target" ] || continue
		echo "$target" > "$queue"
	done
}

function configure_memory_parameters() {
	MemTotal=
	while read -r field value unit; do
		[ "$field" = "MemTotal:" ] || continue
		case "$value" in
			''|*[!0-9]*) break ;;
		esac
		if [ "$unit" = "kB" ] && [ "$value" -gt 0 ]; then
			MemTotal=$value
		fi
		break
	done < /proc/meminfo
	[ -n "$MemTotal" ] || return
	# Set Memory parameters.

	# Use a valid swappiness value for the 5.4 kernel and ZRAM.
	echo 100 > /proc/sys/vm/swappiness

	# Start background reclaim earlier during bursts of app and graphics allocations.
	[ ! -w /proc/sys/vm/watermark_scale_factor ] || echo 20 > /proc/sys/vm/watermark_scale_factor

	# Bound buffered write bursts rather than allowing RAM-sized dirty queues.
	# WBT and MQ-deadline handle the corresponding block-layer latency.
	[ ! -w /proc/sys/vm/dirty_background_bytes ] || echo 33554432 > /proc/sys/vm/dirty_background_bytes
	[ ! -w /proc/sys/vm/dirty_bytes ] || echo 134217728 > /proc/sys/vm/dirty_bytes
	# Disable the feature of watermark boost for 8G and below device
	if [ "$MemTotal" -le 8388608 ] && [ -w /proc/sys/vm/watermark_boost_factor ]; then
		echo 0 > /proc/sys/vm/watermark_boost_factor
	fi
	configure_zram_parameters
	configure_partition_read_ahead

}

# Preserve the original scheduler tunables on kernels exposing their nodes.
# Core control parameters for silver
[ ! -w /sys/devices/system/cpu/cpu0/core_ctl/not_preferred ] || echo 0 0 0 0 1 1 > /sys/devices/system/cpu/cpu0/core_ctl/not_preferred
[ ! -w /sys/devices/system/cpu/cpu0/core_ctl/min_cpus ] || echo 4 > /sys/devices/system/cpu/cpu0/core_ctl/min_cpus
[ ! -w /sys/devices/system/cpu/cpu0/core_ctl/busy_up_thres ] || echo 60 > /sys/devices/system/cpu/cpu0/core_ctl/busy_up_thres
[ ! -w /sys/devices/system/cpu/cpu0/core_ctl/busy_down_thres ] || echo 40 > /sys/devices/system/cpu/cpu0/core_ctl/busy_down_thres
[ ! -w /sys/devices/system/cpu/cpu0/core_ctl/offline_delay_ms ] || echo 100 > /sys/devices/system/cpu/cpu0/core_ctl/offline_delay_ms
[ ! -w /sys/devices/system/cpu/cpu0/core_ctl/task_thres ] || echo 8 > /sys/devices/system/cpu/cpu0/core_ctl/task_thres

# Enable Core control for Silver
[ ! -w /sys/devices/system/cpu/cpu0/core_ctl/enable ] || echo 1 > /sys/devices/system/cpu/cpu0/core_ctl/enable

# Disable Core control on gold
[ ! -w /sys/devices/system/cpu/cpu6/core_ctl/enable ] || echo 0 > /sys/devices/system/cpu/cpu6/core_ctl/enable

# CASS selects the target CPU within each task's allowed mask.
echo 0-2     > /dev/cpuset/background/cpus
echo 0-3     > /dev/cpuset/system-background/cpus
echo 0-7     > /dev/cpuset/foreground/cpus
[ ! -w /dev/cpuset/foreground/boost/cpus ] || echo 4-7 > /dev/cpuset/foreground/boost/cpus
echo 0-7     > /dev/cpuset/top-app/cpus

# Let SurfaceFlinger and RenderEngine use either cluster for demanding frames.
[ ! -w /dev/cpuset/surfaceflinger/cpus ] || echo 2-7 > /dev/cpuset/surfaceflinger/cpus

# configure governor settings for silver cluster
echo "schedutil" > /sys/devices/system/cpu/cpufreq/policy0/scaling_governor
echo 576000 > /sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq

# configure governor settings for gold cluster
echo "schedutil" > /sys/devices/system/cpu/cpufreq/policy6/scaling_governor
echo 691200 > /sys/devices/system/cpu/cpufreq/policy6/scaling_min_freq

# configure input boost settings
[ ! -w /sys/devices/system/cpu/cpu_boost/input_boost_freq ] || echo "0:1516800" > /sys/devices/system/cpu/cpu_boost/input_boost_freq
[ ! -w /sys/devices/system/cpu/cpu_boost/input_boost_ms ] || echo 120 > /sys/devices/system/cpu/cpu_boost/input_boost_ms
[ ! -w /sys/devices/system/cpu/cpu_boost/powerkey_input_boost_freq ] || echo "0:1804800 1:0 2:0 3:0 4:0 5:0 6:2208000 7:0" > /sys/devices/system/cpu/cpu_boost/powerkey_input_boost_freq
[ ! -w /sys/devices/system/cpu/cpu_boost/powerkey_input_boost_ms ] || echo 400 > /sys/devices/system/cpu/cpu_boost/powerkey_input_boost_ms

# Avoid spawning a separate awk process for each devfreq node during boot.
function set_bus_floor() {
	typeset node frequencies freq minimum
	node=$1
	[ -r "$node/available_frequencies" ] && [ -w "$node/min_freq" ] || return 0
	read -r frequencies < "$node/available_frequencies" || return 0
	minimum=
	for freq in $frequencies; do
		case "$freq" in
			''|*[!0-9]*) continue ;;
		esac
		[ "$freq" -gt 0 ] || continue
		if [ -z "$minimum" ] || [ "$freq" -lt "$minimum" ]; then
			minimum=$freq
		fi
	done
	[ -z "$minimum" ] || echo "$minimum" > "$node/min_freq"
}

# Enable bus-dcvs
for device in /sys/devices/platform/soc
do
	for cpubw in $device/*cpu-cpu-ddr-bw/devfreq/*cpu-cpu-ddr-bw
	do
		[ -e "$cpubw/governor" ] || continue

		set_bus_floor "$cpubw"
		echo "bw_hwmon" > $cpubw/governor
		echo "762 1144 1720 2086 2597 2929 3879 5161 5931 6881 7980" > $cpubw/bw_hwmon/mbps_zones
		echo 4 > $cpubw/bw_hwmon/sample_ms
		echo 68 > $cpubw/bw_hwmon/io_percent
		echo 20 > $cpubw/bw_hwmon/hist_memory
		echo 0 > $cpubw/bw_hwmon/hyst_length
		echo 80 > $cpubw/bw_hwmon/down_thres
		echo 0 > $cpubw/bw_hwmon/guard_band_mbps
		echo 250 > $cpubw/bw_hwmon/up_scale
		echo 1600 > $cpubw/bw_hwmon/idle_mbps
		echo 40 > $cpubw/polling_interval
	done

	# configure compute settings for silver latfloor
	for latfloor in $device/*cpu0-cpu*latfloor/devfreq/*cpu0-cpu*latfloor
	do
		[ -e "$latfloor/available_frequencies" ] || continue

		set_bus_floor "$latfloor"
		echo 8 > $latfloor/polling_interval
	done

	# configure compute settings for gold latfloor
	for latfloor in $device/*cpu6-cpu*latfloor/devfreq/*cpu6-cpu*latfloor
	do
		[ -e "$latfloor/available_frequencies" ] || continue

		set_bus_floor "$latfloor"
		echo 8 > $latfloor/polling_interval
	done

	# configure mem_latency settings for DDR scaling
	for memlat in $device/*lat/devfreq/*lat
	do
		[ -e "$memlat/available_frequencies" ] || continue

		set_bus_floor "$memlat"
		echo 8 > $memlat/polling_interval
		echo 400 > $memlat/mem_latency/ratio_ceil
	done

	#Gold CPU6 L3 ratio ceil
	for l3gold in $device/*cpu6-cpu-l3-lat/devfreq/*cpu6-cpu-l3-lat
	do
		[ -e "$l3gold/mem_latency/ratio_ceil" ] || continue
		echo 4000 > $l3gold/mem_latency/ratio_ceil
		echo 25000 > $l3gold/mem_latency/wb_filter_ratio
		echo 60 > $l3gold/mem_latency/wb_pct_thres
	done

	#Gold CPU7 L3 ratio ceil
	for l3gold in $device/*cpu7-cpu-l3-lat/devfreq/*cpu7-cpu-l3-lat
	do
		[ -e "$l3gold/mem_latency/ratio_ceil" ] || continue
		echo 4000 > $l3gold/mem_latency/ratio_ceil
		echo 25000 > $l3gold/mem_latency/wb_filter_ratio
		echo 60 > $l3gold/mem_latency/wb_pct_thres
	done

done

# Apply the original idle setting only on kernels exposing a writable parameter.
[ ! -w /sys/module/lpm_levels/parameters/sleep_disabled ] || echo N > /sys/module/lpm_levels/parameters/sleep_disabled

# Keep short UI bursts responsive on kernels with a unified schedutil limit.
for policy in policy0 policy6; do
	limit=/sys/devices/system/cpu/cpufreq/$policy/schedutil/rate_limit_us
	[ ! -w "$limit" ] || echo 500 > "$limit"
done

# Restore the kernel's non-rotational writeback target if disabled.
queue=/sys/block/sda/queue
if [ -w "$queue/wbt_lat_usec" ] && read -r target < "$queue/wbt_lat_usec" && [ "$target" = 0 ]; then
	echo -1 > "$queue/wbt_lat_usec"
fi

configure_memory_parameters

setprop vendor.post_boot.parsed 1
