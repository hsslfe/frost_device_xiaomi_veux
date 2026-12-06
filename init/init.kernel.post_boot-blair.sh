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
	MemTotal=$(awk '/^MemTotal:/ { print $2; exit }' /proc/meminfo)
	[ -n "$MemTotal" ] || return

	# Zram disk - 75% for < 2GB devices .
	# For >2GB devices, size = 50% of RAM size. Limit the size to 4GB.

	let RamSizeGB="( $MemTotal / 1048576 ) + 1"
	diskSizeUnit=M
	if [ $RamSizeGB -le 2 ]; then
		let zRamSizeMB="( $RamSizeGB * 1024 ) * 3 / 4"
	else
		let zRamSizeMB="( $RamSizeGB * 1024 ) / 2"
	fi

	# use MB avoid 32 bit overflow
	if [ $zRamSizeMB -gt 4096 ]; then
		let zRamSizeMB=4096
	fi

	if [ -f /sys/block/zram0/disksize ]; then
		# Never reformat an already active swap device.
		if grep -q '/zram0[[:space:]]' /proc/swaps; then
			return
		fi
		if [ -f /sys/block/zram0/use_dedup ]; then
			echo 1 > /sys/block/zram0/use_dedup
		fi
		if ! echo "$zRamSizeMB$diskSizeUnit" > /sys/block/zram0/disksize; then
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

function configure_memory_parameters() {
	MemTotal=$(awk '/^MemTotal:/ { print $2; exit }' /proc/meminfo)
	[ -n "$MemTotal" ] || return
	# Set Memory parameters.

	# Use a valid swappiness value for the 5.4 kernel and ZRAM.
	echo 100 > /proc/sys/vm/swappiness

	# Start background reclaim earlier to reduce direct-reclaim stalls.
	echo 20 > /proc/sys/vm/watermark_scale_factor

	# Bound buffered write bursts rather than allowing RAM-sized dirty queues.
	# WBT and MQ-deadline handle the corresponding block-layer latency.
	[ ! -w /proc/sys/vm/dirty_background_bytes ] || echo 33554432 > /proc/sys/vm/dirty_background_bytes
	[ ! -w /proc/sys/vm/dirty_bytes ] || echo 134217728 > /proc/sys/vm/dirty_bytes
	# Disable the feature of watermark boost for 8G and below device
	if [ "$MemTotal" -le 8388608 ] && [ -w /proc/sys/vm/watermark_boost_factor ]; then
		echo 0 > /proc/sys/vm/watermark_boost_factor
	fi
	configure_zram_parameters

}

# Frost uses CASS/PELT and schedutil; legacy core_ctl and cpu_boost
# interfaces are not part of this kernel. Keep CPU idle and hotplug policy
# under the kernel and let Power HAL manage temporary performance hints.

# cpuset parameters
echo 0-2     > /dev/cpuset/background/cpus
echo 0-3     > /dev/cpuset/system-background/cpus
[ ! -w /dev/cpuset/foreground/boost/cpus ] || echo 4-7 > /dev/cpuset/foreground/boost/cpus
echo 0-7     > /dev/cpuset/foreground/cpus
echo 0-7     > /dev/cpuset/top-app/cpus

# configure governor settings for silver cluster
echo "schedutil" > /sys/devices/system/cpu/cpufreq/policy0/scaling_governor
echo 576000 > /sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq

# configure governor settings for gold cluster
echo "schedutil" > /sys/devices/system/cpu/cpufreq/policy6/scaling_governor
echo 691200 > /sys/devices/system/cpu/cpufreq/policy6/scaling_min_freq

# The kernel's schedutil defaults and Power HAL handle frequency updates
# and interaction boosts; do not write removed WALT governor attributes.

# Enable bus-dcvs
for device in /sys/devices/platform/soc
do
	for cpubw in $device/*cpu-cpu-ddr-bw/devfreq/*cpu-cpu-ddr-bw
	do
		[ -e "$cpubw/governor" ] || continue
		min_freq=$(awk '{ for (i = 1; i <= NF; i++) if ($i > 0 && (!min || $i < min)) min = $i } END { if (min) print min }' "$cpubw/available_frequencies")
		[ -z "$min_freq" ] || echo "$min_freq" > "$cpubw/min_freq"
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
		min_freq=$(awk '{ for (i = 1; i <= NF; i++) if ($i > 0 && (!min || $i < min)) min = $i } END { if (min) print min }' "$latfloor/available_frequencies")
		[ -z "$min_freq" ] || echo "$min_freq" > "$latfloor/min_freq"
		echo 8 > $latfloor/polling_interval
	done

	# configure compute settings for gold latfloor
	for latfloor in $device/*cpu6-cpu*latfloor/devfreq/*cpu6-cpu*latfloor
	do
		[ -e "$latfloor/available_frequencies" ] || continue
		min_freq=$(awk '{ for (i = 1; i <= NF; i++) if ($i > 0 && (!min || $i < min)) min = $i } END { if (min) print min }' "$latfloor/available_frequencies")
		[ -z "$min_freq" ] || echo "$min_freq" > "$latfloor/min_freq"
		echo 8 > $latfloor/polling_interval
	done

	# configure mem_latency settings for DDR scaling
	for memlat in $device/*lat/devfreq/*lat
	do
		[ -e "$memlat/available_frequencies" ] || continue
		min_freq=$(awk '{ for (i = 1; i <= NF; i++) if ($i > 0 && (!min || $i < min)) min = $i } END { if (min) print min }' "$memlat/available_frequencies")
		[ -z "$min_freq" ] || echo "$min_freq" > "$memlat/min_freq"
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

echo N > /sys/module/lpm_levels/parameters/sleep_disabled

configure_memory_parameters

setprop vendor.post_boot.parsed 1
