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
	# Round usable KiB up to the RAM tier without promoting exact GiB sizes.
	ram_gib=$(((MemTotal + 1048575) / 1048576))
	if [ "$ram_gib" -le 2 ]; then
		zRamSizeMB=$((ram_gib * 768))
	else
		zRamSizeMB=$((ram_gib * 512))
	fi
	[ "$zRamSizeMB" -le 4096 ] || zRamSizeMB=4096

	if [ -f /sys/block/zram0/disksize ]; then
		# Never reformat an already active swap device.
		[ -r /proc/swaps ] || return 1
		while read -r device rest; do
			case "$device" in
				*/zram0) return 0 ;;
			esac
		done < /proc/swaps
		# Another service may have already configured this device.
		read -r disksize < /sys/block/zram0/disksize || return 1
		[ "$disksize" = 0 ] || return 1
		if [ -f /sys/block/zram0/use_dedup ]; then
			echo 1 > /sys/block/zram0/use_dedup
		fi
		if ! echo "${zRamSizeMB}M" > /sys/block/zram0/disksize; then
			return 1
		fi

		# ZRAM may use more memory than it saves if SLAB_STORE_USER
		# debug option is enabled.
		if [ -e /sys/kernel/slab/zs_handle ]; then
			echo 0 > /sys/kernel/slab/zs_handle/store_user
		fi
		if [ -e /sys/kernel/slab/zspage ]; then
			echo 0 > /sys/kernel/slab/zspage/store_user
		fi

		mkswap /dev/block/zram0 || return 1
		swapon /dev/block/zram0 -p 32758 || return 1
		while read -r device rest; do
			case "$device" in
				*/zram0) return 0 ;;
			esac
		done < /proc/swaps
	fi
	return 1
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

	# Keep the kernel's default reclaim gap under bursty allocations.
	[ ! -w /proc/sys/vm/watermark_scale_factor ] || echo 10 > /proc/sys/vm/watermark_scale_factor

	# Bound buffered write bursts rather than allowing RAM-sized dirty queues.
	# WBT and MQ-deadline handle the corresponding block-layer latency.
	[ ! -w /proc/sys/vm/dirty_background_bytes ] || echo 33554432 > /proc/sys/vm/dirty_background_bytes
	[ ! -w /proc/sys/vm/dirty_bytes ] || echo 134217728 > /proc/sys/vm/dirty_bytes
	# Disable the feature of watermark boost for 8G and below device
	if [ "$MemTotal" -le 8388608 ] && [ -w /proc/sys/vm/watermark_boost_factor ]; then
		echo 0 > /proc/sys/vm/watermark_boost_factor
	fi
	configure_zram_parameters || log -p w -t FrostZRAM "Unable to confirm active zram0 swap"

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

# Setting b.L scheduler parameters
[ ! -w /proc/sys/kernel/sched_downmigrate ] || echo 65 > /proc/sys/kernel/sched_downmigrate
[ ! -w /proc/sys/kernel/sched_upmigrate ] || echo 60 > /proc/sys/kernel/sched_upmigrate
[ ! -w /proc/sys/kernel/sched_group_downmigrate ] || echo 85 > /proc/sys/kernel/sched_group_downmigrate
[ ! -w /proc/sys/kernel/sched_group_upmigrate ] || echo 85 > /proc/sys/kernel/sched_group_upmigrate
[ ! -w /proc/sys/kernel/sched_walt_rotate_big_tasks ] || echo 1 > /proc/sys/kernel/sched_walt_rotate_big_tasks
[ ! -w /proc/sys/kernel/sched_coloc_busy_hysteresis_enable_cpus ] || echo 0 > /proc/sys/kernel/sched_coloc_busy_hysteresis_enable_cpus
[ ! -w /proc/sys/kernel/sched_busy_hysteresis_enable_cpus ] || echo 0 > /proc/sys/kernel/sched_busy_hysteresis_enable_cpus
[ ! -w /proc/sys/kernel/sched_ravg_window_nr_ticks ] || echo 5 > /proc/sys/kernel/sched_ravg_window_nr_ticks

# disable unfiltering
[ ! -w /proc/sys/kernel/sched_task_unfilter_period ] || echo 20000000 > /proc/sys/kernel/sched_task_unfilter_period

# cpuset parameters
echo 0-2     > /dev/cpuset/background/cpus
echo 0-3     > /dev/cpuset/system-background/cpus
echo 0-7     > /dev/cpuset/foreground/cpus
[ ! -w /dev/cpuset/foreground/boost/cpus ] || echo 4-7 > /dev/cpuset/foreground/boost/cpus
echo 0-7     > /dev/cpuset/top-app/cpus

# Turn off scheduler boost at the end
[ ! -w /proc/sys/kernel/sched_boost ] || echo 0 > /proc/sys/kernel/sched_boost

# configure governor settings for silver cluster
echo "schedutil" > /sys/devices/system/cpu/cpufreq/policy0/scaling_governor
[ ! -w /sys/devices/system/cpu/cpufreq/policy0/schedutil/down_rate_limit_us ] || echo 0 > /sys/devices/system/cpu/cpufreq/policy0/schedutil/down_rate_limit_us
[ ! -w /sys/devices/system/cpu/cpufreq/policy0/schedutil/up_rate_limit_us ] || echo 0 > /sys/devices/system/cpu/cpufreq/policy0/schedutil/up_rate_limit_us
[ ! -w /sys/devices/system/cpu/cpufreq/policy0/schedutil/hispeed_freq ] || echo 1113600 > /sys/devices/system/cpu/cpufreq/policy0/schedutil/hispeed_freq
echo 576000 > /sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq

# configure governor settings for gold cluster
echo "schedutil" > /sys/devices/system/cpu/cpufreq/policy6/scaling_governor
[ ! -w /sys/devices/system/cpu/cpufreq/policy6/schedutil/down_rate_limit_us ] || echo 0 > /sys/devices/system/cpu/cpufreq/policy6/schedutil/down_rate_limit_us
[ ! -w /sys/devices/system/cpu/cpufreq/policy6/schedutil/up_rate_limit_us ] || echo 0 > /sys/devices/system/cpu/cpufreq/policy6/schedutil/up_rate_limit_us
[ ! -w /sys/devices/system/cpu/cpufreq/policy6/schedutil/hispeed_freq ] || echo 1228800 > /sys/devices/system/cpu/cpufreq/policy6/schedutil/hispeed_freq
echo 691200 > /sys/devices/system/cpu/cpufreq/policy6/scaling_min_freq

# Colocation V3 settings
[ ! -w /sys/devices/system/cpu/cpufreq/policy0/schedutil/rtg_boost_freq ] || echo 680000 > /sys/devices/system/cpu/cpufreq/policy0/schedutil/rtg_boost_freq
[ ! -w /sys/devices/system/cpu/cpufreq/policy6/schedutil/rtg_boost_freq ] || echo 0 > /sys/devices/system/cpu/cpufreq/policy6/schedutil/rtg_boost_freq
[ ! -w /proc/sys/kernel/sched_min_task_util_for_boost ] || echo 35 > /proc/sys/kernel/sched_min_task_util_for_boost
[ ! -w /proc/sys/kernel/sched_min_task_util_for_colocation ] || echo 35 > /proc/sys/kernel/sched_min_task_util_for_colocation

# sched_load_boost as -6 is equivalent to target load as 85. It is per cpu tunable.
[ ! -w /sys/devices/system/cpu/cpu6/sched_load_boost ] || echo -6 > /sys/devices/system/cpu/cpu6/sched_load_boost
[ ! -w /sys/devices/system/cpu/cpu7/sched_load_boost ] || echo -6 > /sys/devices/system/cpu/cpu7/sched_load_boost
[ ! -w /sys/devices/system/cpu/cpufreq/policy6/schedutil/hispeed_load ] || echo 70 > /sys/devices/system/cpu/cpufreq/policy6/schedutil/hispeed_load

# configure input boost settings
[ ! -w /sys/devices/system/cpu/cpu_boost/input_boost_freq ] || echo "0:1516800" > /sys/devices/system/cpu/cpu_boost/input_boost_freq
[ ! -w /sys/devices/system/cpu/cpu_boost/input_boost_ms ] || echo 120 > /sys/devices/system/cpu/cpu_boost/input_boost_ms
[ ! -w /sys/devices/system/cpu/cpu_boost/powerkey_input_boost_freq ] || echo "0:1804800 1:0 2:0 3:0 4:0 5:0 6:2208000 7:0" > /sys/devices/system/cpu/cpu_boost/powerkey_input_boost_freq
[ ! -w /sys/devices/system/cpu/cpu_boost/powerkey_input_boost_ms ] || echo 400 > /sys/devices/system/cpu/cpu_boost/powerkey_input_boost_ms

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
