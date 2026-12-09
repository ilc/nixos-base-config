# Daily drive-wear log, with a prompt alert when the write rate is over budget.
#
# Once a day, root appends one JSON line to /var/lib/drive-wear/log.jsonl:
# the drive's lifetime writes and wear from SMART, the writes since boot, and
# the write bytes of any cgroups listed in `cgroups` (cumulative for each
# cgroup's lifetime, so compare lines, not values). From the SMART lifetime
# counter it works out the average over the last 7 days; above
# `budgetTBPerDay` (once there are 3 days of lines) it raises a prompt alert (alerts/drive-wear, the same
# mechanism as the backup alerts), and clears it once the average is back
# under. The budget is the rate that keeps the drive within its rated
# endurance until the date it has to last to.
#
# A second alert, alerts/drive-errors, watches health rather than wear, since
# in field studies uncorrectable errors and bad blocks predicted failure
# better than wear did, and a drive that starts erroring tends to keep on
# (Schroeder et al., FAST '16). It is raised the day, against the previous
# line, that media errors or error-log entries rise, the available spare
# falls or reaches its threshold, the wear percentage jumps by more than one
# point, or a critical warning is set. It stays raised until a person has
# looked and removes it (sudo rm /var/lib/backup-status/alerts/drive-errors),
# because a drive that errored once is news even if the count stops rising.
#
# `extraDrives` watches more drives the same way, each with its own budget, its
# own daily unit (drive-wear-<name>), log (<name>.jsonl) and alerts
# (drive-wear-<name>, drive-errors-<name>). Name drives by /dev/disk/by-id: with
# more than one NVMe drive, nvme0n1 and nvme1n1 can swap at boot.
{ config, lib, pkgs, ... }:

let
  cfg = config.services.drive-wear;
  logDir = "/var/lib/drive-wear";
  alertDir = "/var/lib/backup-status/alerts";
  cgroupsJson = pkgs.writeText "drive-wear-cgroups.json" (builtins.toJSON cfg.cgroups);
  noCgroupsJson = pkgs.writeText "drive-wear-no-cgroups.json" "{}";

  # One drive's daily script. log and suffix keep each drive's file and alerts
  # apart; the main drive keeps the original names.
  mkScript = { device, budget, log, suffix, groups }: ''
        set -eu
        dev=$(readlink -f ${lib.escapeShellArg device})
        blk=''${dev##*/}
        majmin=$(cat /sys/block/$blk/dev)
        now=$(date -u +%s)

        # smartctl's exit status is a bitmask that is non-zero for logged
        # past errors too; the JSON is what matters.
        smart=$(smartctl -j -a "$dev" || true)

        boot_written=$(( $(awk '{print $7}' /sys/block/$blk/stat) * 512 ))
        uptime=$(cut -d. -f1 /proc/uptime)

        groups='{}'
        for name in $(jq -r 'keys[]' ${groups}); do
          path=$(jq -r --arg n "$name" '.[$n]' ${groups})
          w=$(awk -v d="$majmin" '$1 == d { for (i = 2; i <= NF; i++) if ($i ~ /^wbytes=/) { sub(/^wbytes=/, "", $i); print $i } }' \
                "/sys/fs/cgroup/$path/io.stat" 2>/dev/null || true)
          groups=$(jq -c --arg n "$name" --arg w "''${w:-}" '. + {($n): (if $w == "" then null else ($w | tonumber) end)}' <<<"$groups")
        done

        line=$(jq -nc --argjson now "$now" --argjson s "$smart" --argjson bw "$boot_written" \
                 --argjson up "$uptime" --argjson g "$groups" '{
          time: ($now | todate),
          epoch: $now,
          written_bytes: (($s.nvme_smart_health_information_log.data_units_written // null) | if . == null then null else . * 512000 end),
          read_bytes: (($s.nvme_smart_health_information_log.data_units_read // null) | if . == null then null else . * 512000 end),
          percentage_used: ($s.nvme_smart_health_information_log.percentage_used // null),
          available_spare: ($s.nvme_smart_health_information_log.available_spare // null),
          available_spare_threshold: ($s.nvme_smart_health_information_log.available_spare_threshold // null),
          media_errors: ($s.nvme_smart_health_information_log.media_errors // null),
          error_log_entries: ($s.nvme_smart_health_information_log.num_err_log_entries // null),
          unsafe_shutdowns: ($s.nvme_smart_health_information_log.unsafe_shutdowns // null),
          power_on_hours: ($s.power_on_time.hours // null),
          critical_warning: ($s.nvme_smart_health_information_log.critical_warning // null),
          since_boot_written_bytes: $bw,
          uptime_seconds: $up,
          cgroup_written_bytes: $g
        }')
        printf '%s\n' "$line" >> ${logDir}/${log}

        # 7-day average from the lifetime counter: the newest line against the
        # oldest line no older than 8 days, once they are at least 3 days apart
        # (one heavy day alone is not a trend).
        avg=$(jq -rs --argjson budget ${toString budget} '
          map(select(.written_bytes != null)) as $l
          | ($l | last) as $b
          | ($l | map(select(.epoch >= $b.epoch - 8 * 86400)) | first) as $a
          | if ($b.epoch - $a.epoch) < 3 * 86400 then empty
            else (($b.written_bytes - $a.written_bytes) / 1e12 / (($b.epoch - $a.epoch) / 86400)) as $r
            | "\($r * 100 | round / 100) \(if $r > $budget then "over" else "ok" end) \(($b.epoch - $a.epoch) / 86400 | round)"
            end' ${logDir}/${log})
        mkdir -p ${alertDir}
        case "$avg" in
          *" over "*)
            set -- $avg
            echo "drive-wear${suffix}: writing $1 TB/day over the last $3 days, budget ${toString budget}" > ${alertDir}/drive-wear${suffix}.tmp
            mv ${alertDir}/drive-wear${suffix}.tmp ${alertDir}/drive-wear${suffix} ;;
          *" ok "*) rm -f ${alertDir}/drive-wear${suffix} ;;
        esac

        # Health: this line against the previous one. Raised, never cleared here.
        why=$(jq -rs '
          (.[-1]) as $b | (if length > 1 then .[-2] else null end) as $a
          | [ (if ($b.critical_warning // 0) != 0 then "critical warning \($b.critical_warning)" else empty end),
              (if $b.available_spare != null and $b.available_spare_threshold != null
                  and $b.available_spare <= $b.available_spare_threshold
               then "spare \($b.available_spare)% at or below its \($b.available_spare_threshold)% threshold" else empty end),
              (if $a == null then empty else
                 (if ($b.media_errors // 0) > ($a.media_errors // 0)
                  then "media errors \($a.media_errors) -> \($b.media_errors)" else empty end),
                 (if ($b.error_log_entries // 0) > ($a.error_log_entries // 0) and $a.error_log_entries != null
                  then "error-log entries \($a.error_log_entries) -> \($b.error_log_entries)" else empty end),
                 (if $b.available_spare != null and $a.available_spare != null and $b.available_spare < $a.available_spare
                  then "spare \($a.available_spare)% -> \($b.available_spare)%" else empty end),
                 (if $b.percentage_used != null and $a.percentage_used != null and ($b.percentage_used - $a.percentage_used) > 1
                  then "wear \($a.percentage_used)% -> \($b.percentage_used)%" else empty end)
               end) ]
          | join("; ")' ${logDir}/${log})
        if [ -n "$why" ]; then
          echo "drive-errors${suffix}: $why (check smartctl -a ''${dev}; remove this alert once looked at)" > ${alertDir}/drive-errors${suffix}.tmp
          mv ${alertDir}/drive-errors${suffix}.tmp ${alertDir}/drive-errors${suffix}
        fi
  '';
in
{
  options.services.drive-wear = {
    enable = lib.mkEnableOption "the daily drive-wear log and budget alert";
    device = lib.mkOption {
      type = lib.types.str;
      example = "/dev/nvme0n1";
      description = "The drive to read: a block device that smartctl and /sys/block both know.";
    };
    budgetTBPerDay = lib.mkOption {
      type = lib.types.float;
      description = "Alert when the 7-day average of lifetime writes exceeds this many TB (10^12 bytes) per day.";
    };
    cgroups = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = { builds = "/user.slice/user-1000.slice/user@1000.service/app.slice"; };
      description = "Name to cgroup path (relative to /sys/fs/cgroup) whose write bytes on the drive are logged.";
    };
    extraDrives = lib.mkOption {
      default = { };
      example = { scratch = { device = "/dev/disk/by-id/nvme-EXAMPLE_SERIAL"; budgetTBPerDay = 2.7; }; };
      description = "More drives to log and alert on, each under its own name. Their cgroup write bytes are not logged.";
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          device = lib.mkOption {
            type = lib.types.str;
            description = "The drive, preferably as /dev/disk/by-id/..., since NVMe names can change between boots.";
          };
          budgetTBPerDay = lib.mkOption {
            type = lib.types.float;
            description = "Alert when this drive's 7-day average of lifetime writes exceeds this many TB per day.";
          };
        };
      });
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.rules = [ "d ${logDir} 0755 root root -" ];

    systemd.services = {
      drive-wear = {
        description = "Log drive wear and alert when writes are over budget";
        serviceConfig.Type = "oneshot";
        path = [ pkgs.smartmontools pkgs.jq pkgs.coreutils pkgs.gawk ];
        script = mkScript {
          inherit (cfg) device;
          budget = cfg.budgetTBPerDay;
          log = "log.jsonl";
          suffix = "";
          groups = cgroupsJson;
        };
      };
    } // lib.mapAttrs' (name: d: lib.nameValuePair "drive-wear-${name}" {
      description = "Log the ${name} drive's wear and alert when its writes are over budget";
      serviceConfig.Type = "oneshot";
      path = [ pkgs.smartmontools pkgs.jq pkgs.coreutils pkgs.gawk ];
      script = mkScript {
        inherit (d) device;
        budget = d.budgetTBPerDay;
        log = "${name}.jsonl";
        suffix = "-${name}";
        groups = noCgroupsJson;
      };
    }) cfg.extraDrives;

    systemd.timers = {
      drive-wear = {
        wantedBy = [ "timers.target" ];
        timerConfig = { OnCalendar = "daily"; Persistent = true; OnBootSec = "10min"; };
      };
    } // lib.mapAttrs' (name: _: lib.nameValuePair "drive-wear-${name}" {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnCalendar = "daily"; Persistent = true; OnBootSec = "10min"; };
    }) cfg.extraDrives;
  };
}
