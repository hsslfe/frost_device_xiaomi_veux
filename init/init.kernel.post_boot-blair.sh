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
		read -r size < /sys/block/zram0/disksize || return 0
		[ "$size" = 0 ] || return 0
		if [ -f /sys/block/zram0/use_dedup ]; then
			echo 1 > /sys/block/zram0/use_dedup
		fi
		if ! echo "${zRamSizeMB}M" > /sys/block/zram0/disksize; then
			return
		fi

		# ZRAM may use more memory than it saves if SLAB_STORE_USER
		# debug option is enabled.
		if [ -w /sys/kernel/slab/zs_handle/store_user ]; then
			echo 0 > /sys/kernel/slab/zs_handle/store_user
		fi
		if [ -w /sys/kernel/slab/zspage/store_user ]; then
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
	[ ! -w /proc/sys/vm/watermark_scale_factor ] || echo 50 > /proc/sys/vm/watermark_scale_factor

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

# Preserve a running governor when it is already configured.
function select_governor() {
	typeset path current
	path=$1
	[ -w "$path" ] || return 0
	if [ -r "$path" ] && read -r current < "$path" && [ "$current" = "$2" ]; then
		return 0
	fi
	echo "$2" > "$path"
}

for policy in /sys/devices/system/cpu/cpufreq/policy0 /sys/devices/system/cpu/cpufreq/policy6; do
	select_governor "$policy/scaling_governor" schedutil
	# Start at the hardware floor before Power HAL takes over.
	if [ -w "$policy/scaling_min_freq" ] && [ -r "$policy/cpuinfo_min_freq" ] &&
	   read -r floor < "$policy/cpuinfo_min_freq"; then
		case "$floor" in
			''|*[!0-9]*|0) continue ;;
		esac
		echo "$floor" > "$policy/scaling_min_freq"
	fi
done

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
		select_governor "$cpubw/governor" bw_hwmon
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

	# Program each memory latency monitor once. Only the performance
	# cores use the L3 writeback filter.
	for memlat in "$device"/*lat/devfreq/*lat; do
		[ -e "$memlat/available_frequencies" ] || continue
		set_bus_floor "$memlat"
		[ ! -w "$memlat/polling_interval" ] || echo 8 > "$memlat/polling_interval"
		monitor="$memlat/mem_latency"
		[ -w "$monitor/ratio_ceil" ] || continue
		case "$memlat" in
			*cpu[67]-cpu-l3-lat)
				echo 4000 > "$monitor/ratio_ceil"
				[ ! -w "$monitor/wb_filter_ratio" ] || echo 25000 > "$monitor/wb_filter_ratio"
				[ ! -w "$monitor/wb_pct_thres" ] || echo 60 > "$monitor/wb_pct_thres"
				;;
			*) echo 400 > "$monitor/ratio_ceil" ;;
		esac
	done

done

# Apply the original idle setting only on kernels exposing a writable parameter.
[ ! -w /sys/module/lpm_levels/parameters/sleep_disabled ] || echo N > /sys/module/lpm_levels/parameters/sleep_disabled

# Keep short UI bursts responsive on kernels with a unified schedutil limit.
for policy in policy0 policy6; do
	limit=/sys/devices/system/cpu/cpufreq/$policy/schedutil/rate_limit_us
	[ ! -w "$limit" ] || echo 500 > "$limit"
done

# Respect BFQ's own writeback policy. Only restore WBT on mq-deadline.
queue=/sys/block/sda/queue
if [ -r "$queue/scheduler" ] && read -r schedulers < "$queue/scheduler"; then
	case "$schedulers" in
		*"[mq-deadline]"*)
			if [ -w "$queue/wbt_lat_usec" ] && read -r target < "$queue/wbt_lat_usec" && [ "$target" = 0 ]; then
				echo -1 > "$queue/wbt_lat_usec"
			fi
			;;
	esac
fi

configure_memory_parameters

# Prefer FQ pacing when the running kernel supports BBR.
if [ -w /proc/sys/net/core/default_qdisc ] && [ -r /proc/sys/net/ipv4/tcp_available_congestion_control ]; then
	read -r tcp_cc < /proc/sys/net/ipv4/tcp_available_congestion_control
	case " $tcp_cc " in
		*" bbr "*) echo fq > /proc/sys/net/core/default_qdisc ;;
	esac
fi

setprop vendor.post_boot.parsed 1
