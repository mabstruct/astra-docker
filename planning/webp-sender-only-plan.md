# WebP Sender-Only Plan (ROS 2 Humble)

Date: 2025-09-25
Scope: Sender side only. Do not plan, modify, or depend on any recipient/consumer implementation.

## Objective
Implement a WebP-based image sender that subscribes to Astra camera images and publishes `sensor_msgs/CompressedImage` with raw WebP bytes. This removes NumPy API coupling and reduces bandwidth. Recipient/consumer is explicitly out of scope for this plan.

## Constraints & Decisions
- No Base64 or JSON wrappers (wastes bandwidth, adds CPU). Use raw bytes.
- Use `sensor_msgs/CompressedImage` (standard message for compressed binary image data).
- Only touch the sender side (Astra + new bridge). No changes to `yolo_ros` or other consumers.
- Keep dependencies minimal and compatible with Astra container (NumPy 1.x + cv_bridge).

## High-Level Design

Current (failing):
Astra → sensor_msgs/Image (cv_bridge + NumPy 1.x) → [downstream] → NumPy 2.x → crash

New (sender-only):
Astra → WebP Bridge Node → sensor_msgs/CompressedImage (format="webp") → [downstream TBD]

## Message Contracts
- Input: `sensor_msgs/Image` (e.g., `/camera/color/image_raw`)
- Output: `sensor_msgs/CompressedImage`
  - `header`: passthrough from input
  - `format`: "webp"
  - `data`: WebP bytes from `cv2.imencode('.webp', image, params)`

## Package Plan (webp_bridge)

Directory structure:
/Users/mab/dev/ros_ws/src/webp_bridge/
- package.xml
- setup.py
- resource/webp_bridge
- webp_bridge/
  - __init__.py
  - webp_image_bridge.py (rclpy node)
- launch/
  - webp_bridge.launch.py
- config/
  - webp_defaults.yaml (sender parameters)

Node behavior (webp_image_bridge.py):
- Subscribe: `/camera/color/image_raw` (configurable)
- Convert: cv_bridge → cv2 BGR image
- Encode: OpenCV WebP (cv2.imencode '.webp')
- Publish: `sensor_msgs/CompressedImage` to `/camera/webp_compressed` (configurable)
- Parameters (with sane defaults for ROSBot ARM):
  - webp_quality: int [0..100] (default 85)
  - webp_lossless: bool (default false)
  - webp_method: int [0..6] (default 4)
  - input_topic: string (default "/camera/color/image_raw")
  - output_topic: string (default "/camera/webp_compressed")
  - publish_rate_limit: float Hz (default 8.0)
- Logging: periodic compression ratio and latency via rclpy logger only (no custom msgs)
- QoS: BEST_EFFORT for camera input (drop OK), RELIABLE for compressed output

Launch file (webp_bridge.launch.py):
- Expose parameters above with defaults
- No recipient references

Config (webp_defaults.yaml):
- Tuned defaults for ROSBot CPU/network

## Containerization

Dockerfile (Dockerfile.webp_bridge):
- Base: ros:humble-ros-base
- Install: python3-opencv, ros-humble-cv-bridge, ros-humble-sensor-msgs, ros-humble-std-msgs
- Pip: opencv-python, numpy (<2.0.0 acceptable for Astra side), Pillow optional
- Build: `colcon build --packages-select webp_bridge`
- Entrypoint: source ROS env + `ros2 launch webp_bridge webp_bridge.launch.py --ros-args --params-file /ws/config/webp_bridge.yaml`

Compose addition (sender-only):
- New service: `webp_bridge`
- depends_on: `astra`
- volumes: mount `config/webp_bridge.yaml`
- environment: ROS vars only; no changes to other services
- healthcheck: check `/camera/webp_compressed` exists

Note: Do NOT modify `yolo_ros` or any consumer. Keep this strictly additive.

## Validation Plan (Sender Only)

Functional checks:
- Container up: `docker ps | grep webp_bridge`
- Logs healthy: encode rate, compression stats emitting
- Topics visible: `ros2 topic list` shows `/camera/webp_compressed`
- Topic rate: `ros2 topic hz /camera/webp_compressed` (~6–8 Hz default)
- Bandwidth: `ros2 topic bw /camera/webp_compressed` significantly lower than raw

Quality gates:
- Compression ratio target: ≥4x average
- Latency: ≤50 ms per frame on ROSBot ARM CPU
- CPU usage: ≤30% of one core (observed via `docker stats`)

Edge cases to handle:
- Camera not available yet: retry until `/camera/color/image_raw` present
- Encoding failure: log error and continue (skip frame)
- Rate limit engaged: drop frames when above target rate
- Lossless mode enabled: expect higher CPU; document tradeoff

## Risks and Mitigations
- OpenCV/WebP support mismatch on ARM: include `libwebp-dev` and test `cv2.imencode('.webp', ...)` early
- cv_bridge availability in Astra base: use distro packages (`ros-humble-cv-bridge`)
- Resource contention: start with conservative rate (6–8 Hz), tune upward

## Deliverables
- ROS 2 package `webp_bridge` (sender-only) ready to build with colcon
- Dockerfile.webp_bridge for containerized deployment
- Launch + YAML config for easy tuning
- Compose snippet adding only the `webp_bridge` service
- README section (in this plan) that documents parameters and validation steps

## Timeline
- Dev (node + launch + config): 2–3 hours
- Containerization: 1–2 hours
- On-robot validation: 1–2 hours

## Next Steps (Out of Scope Here)
- Recipient/consumer that subscribes to `/camera/webp_compressed` and decodes WebP
- E2E wiring into detection pipeline

## Appendix: Parameter Reference

- webp_quality (int, 0–100): Higher is better quality, larger size. Default 85.
- webp_lossless (bool): True = lossless, larger and slower; False = lossy. Default false.
- webp_method (int, 0–6): Compression effort; higher compresses better but slower. Default 4.
- publish_rate_limit (float Hz): Max publish frequency; frames above this may be dropped. Default 8.0.
- input_topic (string): Default "/camera/color/image_raw".
- output_topic (string): Default "/camera/webp_compressed".
