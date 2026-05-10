# RPLIDAR Diagnostic Status & Investigation Plan
Date: 2025-09-26
Scope: Assess why `rplidar` service (container `rplidar`) starts but no LiDAR data (e.g. no `/scan` messages) appear.

## 1. Current Known State (From compose configuration)
- Container image: `husarion/rplidar:humble`
- Command: `ros2 launch sllidar_ros2 sllidar_launch.py serial_baudrate:=${RPLIDAR_BAUDRATE:-256000}`
- Device mapping: `${LIDAR_SERIAL}:/dev/ttyUSB0` (host env must export real device path)
- Middleware: `rmw_fastrtps_cpp`
- No explicit frame id override in compose (driver default typically `laser_frame` or `base_scan`)

## 2. Common Failure Modes (Ranked Likelihood)
| Likelihood | Cause | Symptom | Confirmation Command | Remediation |
|------------|-------|---------|-----------------------|-------------|
| High | Wrong serial device or env var unset (`LIDAR_SERIAL`) | Container up, no `/scan` topic | `echo $LIDAR_SERIAL` inside host before compose | Set correct `/dev/ttyUSBX` (use `dmesg | grep ttyUSB`) |
| High | Baud rate mismatch | Driver log warnings / no packets | `docker logs rplidar | grep -i baud` | Match hardware (A1/A2 often 115200 or 256000; S1/S2 higher) |
| Medium | USB power / loose cable | Occasional connect/disconnect in `dmesg` | `dmesg | tail` on host | Secure cable / powered hub |
| Medium | Serial permission / lock conflict | Port busy errors | `fuser /dev/ttyUSBX` on host | Stop conflicting process / unique mapping |
| Medium | RF interference / noisy environment | High CRC error count | Driver logs show checksum errors | Reseat hardware / shorten cable |
| Low | DDS QoS mismatch (unlikely for /scan) | Topic exists but subscriber timeout | `ros2 topic info /scan` | Force RELIABLE or BEST_EFFORT matching |
| Low | Time sync / TF missing | Scan present but ignored by consumers | `ros2 topic hz /scan` + `ros2 run tf2_tools view_frames` | Add static transform publisher |

## 3. Target Topics / Expected Outputs
| Topic | Type | Expectation |
|-------|------|-------------|
| `/scan` | `sensor_msgs/msg/LaserScan` | >=5–10 Hz continuous stream |
| `/tf` (indirect) | `tf2_msgs/TFMessage` | Frame chain includes `laser_frame` |
| `/rosout` | `rcl_interfaces/msg/Log` | No repeating serial timeout errors |

## 4. Structured Diagnostic Procedure
### Phase A: Container & Device Sanity
1. Verify container running:
   - `rosbot_exec "docker ps | grep rplidar"`
2. Inspect logs for immediate serial errors:
   - `rosbot_exec "docker logs rplidar --tail 50"`
3. Confirm device mapping on host:
   - `rosbot_exec "ls -l ${LIDAR_SERIAL} || echo 'Device missing'"`
4. Validate inside container that `/dev/ttyUSB0` exists:
   - `rosbot_exec "docker exec rplidar ls -l /dev/ttyUSB0"`

### Phase B: ROS Topic Presence & QoS
5. List topics related to scan:
   - `rosbot_exec "docker exec rplidar bash -c 'source /opt/ros/humble/setup.bash && ros2 topic list | grep scan || echo no-scan'"`
6. If `/scan` present, show info:
   - `rosbot_exec "docker exec rplidar bash -c 'source /opt/ros/humble/setup.bash && ros2 topic info /scan'"`
7. Check publication rate:
   - `rosbot_exec "docker exec rplidar bash -c 'source /opt/ros/humble/setup.bash && ros2 topic hz /scan --window 20'"`

### Phase C: Driver-Level Detail
8. Full logs scan for errors:
   - `rosbot_exec "docker logs rplidar | egrep -i 'error|fail|baud|serial|timeout' | tail -30"`
9. Baud test (if suspected): temporarily run at 115200 (manual test) by overriding command.
10. Detect driver variant (SLLIDAR vs old rplidar):
    - `rosbot_exec "docker exec rplidar bash -c 'grep -R "SLLIDAR" -n /ros2_ws 2>/dev/null | head'"` (if workspace exists)

### Phase D: Hardware Validation
11. Host dmesg for USB enumeration:
   - `rosbot_exec "dmesg | grep -i ttyUSB | tail -10"`
12. Check for port reuse conflict with micro-ROS or other device.
13. If multiple USB devices: enumerate:
   - `rosbot_exec "ls -1 /dev/ttyUSB*"`

### Phase E: Advanced (Only if still no data)
14. Raw serial sniff (host side):
   - `rosbot_exec "stty -F ${LIDAR_SERIAL} 256000 && head -c 20 ${LIDAR_SERIAL} | hexdump -C"`
15. Fallback test with known-good external tool (if packaged) – out of scope unless needed.

## 5. Automated Aggregated Script (Proposed)
Create helper script `scripts/rplidar_diagnose.sh` (not yet created) to run steps 1–13 and emit JSON summary with keys:
```
{
  "container_running": true,
  "scan_topic_present": false,
  "last_errors": ["Serial timeout"],
  "baudrate": 256000,
  "device_present": true,
  "recommendation": "Try lower baudrate 115200"
}
```

## 6. Decision Outcomes
| Observation | Next Action |
|-------------|------------|
| No container | Recreate service via compose |
| Container up, no `/scan` topic, port ok | Lower baudrate test (115200) |
| `/scan` topic present, zero rate | Check logs for timeouts / CRC errors |
| Frequent timeouts | Cable / power / EMI mitigation |
| High CRC but some packets | Reduce baud or replace cable |
| Good `/scan` but downstream still fails | Out of scope (Phase 3+ integration) |

## 7. Remediation Playbook
1. Adjust compose line:
   - Change `serial_baudrate:=256000` → `serial_baudrate:=115200` (test stability)
2. Explicitly set frame id if needed:
   - Add `frame_id:=laser_frame`
3. Add `--ros-args --log-level sllidar_ros2:=debug` for deeper logs.
4. If device enumeration flaps → powered USB hub or shorter cable.
5. If port conflict suspected: reserve unique `/dev/serial/by-id/...` path and map that instead of generic `/dev/ttyUSB0`.

## 8. Compose Adjustment Example (Test Variant)
(Not yet applied – for future if needed)
```
rplidar:
  image: husarion/rplidar:humble
  devices:
    - ${LIDAR_SERIAL:?}:/dev/ttyUSB0
  environment:
    RMW_IMPLEMENTATION: rmw_fastrtps_cpp
    ROS_DOMAIN_ID: "0"
  command: >
    ros2 launch sllidar_ros2 sllidar_launch.py
      serial_baudrate:=115200
      frame_id:=laser_frame
      --ros-args --log-level warn
```

## 9. Metrics to Capture (Once Data Flows)
| Metric | Target |
|--------|--------|
| Scan rate | 5–10 Hz (model dependent) |
| Consecutive timeout errors | 0 |
| CPU usage (container) | <10% single core avg |
| Latency (scan timestamp vs receipt) | <100 ms |

## 10. Open Questions
- Actual hardware model (A1/A2/S1/S2?) – determines optimal baud.
- Current value of `$LIDAR_SERIAL` on host when launching compose?
- Any recent USB enumeration changes (new devices added)?

## 11. Next Immediate Action
Run Phase A + B commands via AI agent helpers to classify failure mode, then branch per Decision Outcomes.

---
Status: Awaiting live data collection.  
Blocking Items: None (need runtime command results).  
Prepared By: Automated diagnostic report generator.
