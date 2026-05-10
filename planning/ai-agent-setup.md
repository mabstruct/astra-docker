# AI Agent Mode Setup for ROSBot Remote Access

## Overview
Enable AI coding agents to execute Phase 1 diagnostics and subsequent phases on ROSBot 2 PRO via secure remote access methods.

## Current Barriers for AI Agent Mode
1. **SSH Authentication**: AI agents need secure credential management
2. **Remote Command Execution**: Structured way to run commands and capture output
3. **Output Analysis**: Parse remote system state and make decisions
4. **Network Connectivity**: Reliable connection to ROSBot over network
5. **State Persistence**: Store diagnostic results between AI agent sessions

## Solution Strategies

### Strategy 1: SSH Key-Based Authentication (Recommended)
**Setup secure, passwordless SSH access for AI agents**

#### Step 1.1: Generate SSH Key Pair on Development Machine
```bash
# Generate SSH key specifically for AI agent access
ssh-keygen -t ed25519 -f ~/.ssh/rosbot_ai_agent -C "ai-agent@rosbot-access"

# Set appropriate permissions
chmod 600 ~/.ssh/rosbot_ai_agent
chmod 644 ~/.ssh/rosbot_ai_agent.pub
```

#### Step 1.2: Deploy Public Key to ROSBot
```bash
# Copy public key to ROSBot (requires initial password auth)
ssh-copy-id -i ~/.ssh/rosbot_ai_agent.pub rosbot@<robot-ip>

# Alternative: Manual key installation
cat ~/.ssh/rosbot_ai_agent.pub | ssh rosbot@<robot-ip> "mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"
```

#### Step 1.3: Create SSH Configuration
```bash
# Add to ~/.ssh/config
cat >> ~/.ssh/config << 'EOF'
Host rosbot-ai
    HostName <robot-ip>
    User rosbot
    IdentityFile ~/.ssh/rosbot_ai_agent
    IdentitiesOnly yes
    ConnectTimeout 10
    ServerAliveInterval 60
    ServerAliveCountMax 3
EOF
```

#### Step 1.4: Test AI Agent SSH Access
```bash
# Test passwordless connection
ssh rosbot-ai "echo 'AI Agent SSH access successful'"

# Test Docker access
ssh rosbot-ai "docker ps --format 'table {{.Names}}\t{{.Status}}'"
```

#### Step 1.5: Environment Variables for Automation (NEW)
Set one of the following in shells where AI automation runs:

Preferred (single token target, leverages SSH config):
```bash
export ROSBOT_TARGET=rosbot-ai
```

Alternate (explicit user + IP):
```bash
export ROSBOT_HOST=192.168.1.42   # robot IP
export ROSBOT_USER=rosbot         # optional (defaults to rosbot)
```

You can also embed user in host:
```bash
export ROSBOT_HOST=rosbot@192.168.1.42
```

Priority order inside scripts:
1. ROSBOT_TARGET (alias or user@host)
2. ROSBOT_HOST (+ ROSBOT_USER if no @ present)
3. rosbot_exec helper function (if sourced and FORCE_SSH unset)

If you see Permission denied (publickey,password) using user@IP but alias works, define ROSBOT_TARGET=rosbot-ai to force the alias (so SSH picks up IdentityFile and User from config).


---

### Strategy 2: Remote Execution Scripts for AI Agents
**Structured command execution with output capture and analysis**

#### Step 2.1: Create Remote Diagnostic Scripts
```bash
# Create AI-friendly diagnostic script on ROSBot
cat > /tmp/deploy_ai_scripts.sh << 'EOF'
#!/bin/bash
echo "Deploying AI agent diagnostic scripts to ROSBot..."

# Deploy main diagnostic script
ssh rosbot-ai "mkdir -p ~/ai-agent-scripts"

ssh rosbot-ai "cat > ~/ai-agent-scripts/phase1-diagnostic.sh" << 'DIAGNOSTIC'
#!/bin/bash
# AI Agent Phase 1 Diagnostic Script
# Returns structured JSON output for automated parsing

echo "{"
echo '"timestamp": "'$(date -Iseconds)'",'
echo '"hostname": "'$(hostname)'",'

# System info
echo '"system": {'
echo '  "storage_usage": "'$(df -h / | awk 'NR==2{print $5}')'",'
echo '  "memory_usage": "'$(free | awk 'NR==2{printf "%.1f", $3*100/($3+$4)}')%",'
echo '  "cpu_count": "'$(nproc)'",'
echo '  "architecture": "'$(uname -m)'"'
echo '},'

# Container status
echo '"containers": {'
containers=$(docker ps --format "{{.Names}}" 2>/dev/null || echo "")
if [ -n "$containers" ]; then
  echo '  "running": ['
  first=true
  for container in $containers; do
    if [ "$first" = true ]; then first=false; else echo ','; fi
    status=$(docker inspect $container --format "{{.State.Status}}" 2>/dev/null || echo "unknown")
    echo '    {"name": "'$container'", "status": "'$status'"}'
  done
  echo '  ],'
else
  echo '  "running": [],'
fi

# Check for yolo image
yolo_image=$(docker images yolo_ros_cpu:local --format "{{.Repository}}" 2>/dev/null | head -1)
echo '  "yolo_image_exists": '$(if [ "$yolo_image" = "yolo_ros_cpu" ]; then echo "true"; else echo "false"; fi)','

# Docker resource usage
echo '  "docker_storage": "'$(docker system df --format "{{.Size}}" 2>/dev/null | head -1 || echo "unknown")'"'
echo '},'

# ROS topics (if any containers running)
echo '"ros_topics": {'
if [ -n "$containers" ]; then
  camera_topics=$(docker exec astra bash -c "source /opt/ros/humble/setup.bash && timeout 5s ros2 topic list 2>/dev/null | grep camera" 2>/dev/null || echo "")
  yolo_topics=$(docker exec yolo_ros bash -c "source /opt/ros/humble/setup.bash && source /ws/install/setup.bash && timeout 5s ros2 topic list 2>/dev/null | grep yolo" 2>/dev/null || echo "")
  
  echo '  "camera_topics": ['
  if [ -n "$camera_topics" ]; then
    echo "$camera_topics" | while read topic; do
      echo "    \"$topic\""
    done | paste -sd ',' -
  fi
  echo '  ],'
  
  echo '  "yolo_topics": ['
  if [ -n "$yolo_topics" ]; then
    echo "$yolo_topics" | while read topic; do
      echo "    \"$topic\""  
    done | paste -sd ',' -
  fi
  echo '  ]'
else
  echo '  "camera_topics": [], "yolo_topics": []'
fi
echo '}'

echo "}"
DIAGNOSTIC

chmod +x ~/ai-agent-scripts/phase1-diagnostic.sh
EOF

# Execute deployment
chmod +x /tmp/deploy_ai_scripts.sh
/tmp/deploy_ai_scripts.sh
```

#### Step 2.2: Create AI Agent Helper Functions
```bash
# Create local helper functions for AI agents
cat > ~/ai-agent-helpers.sh << 'EOF'
#!/bin/bash
# AI Agent Helper Functions for ROSBot Management

# Function: Execute remote diagnostic and parse results
rosbot_diagnostic() {
    echo "🔍 Running ROSBot diagnostic..."
    local output=$(ssh rosbot-ai "~/ai-agent-scripts/phase1-diagnostic.sh" 2>/dev/null)
    
    if [ $? -eq 0 ]; then
        echo "$output" > /tmp/rosbot_diagnostic.json
        echo "✅ Diagnostic completed. Results in /tmp/rosbot_diagnostic.json"
        return 0
    else
        echo "❌ Diagnostic failed. Check connection to ROSBot."
        return 1
    fi
}

# Function: Check specific container status
rosbot_container_status() {
    local container_name=$1
    ssh rosbot-ai "docker ps --filter name=$container_name --format '{{.Names}}: {{.Status}}'" 2>/dev/null
}

# Function: Get container logs  
rosbot_container_logs() {
    local container_name=$1
    local lines=${2:-20}
    ssh rosbot-ai "docker logs $container_name --tail $lines" 2>/dev/null
}

# Function: Execute ROS command in container
rosbot_ros_command() {
    local container_name=$1
    local ros_command=$2
    ssh rosbot-ai "docker exec -it $container_name bash -c 'source /opt/ros/humble/setup.bash && $ros_command'" 2>/dev/null
}

# Function: Transfer file to ROSBot
rosbot_transfer_file() {
    local local_file=$1
    local remote_path=${2:-~/}
    echo "📤 Transferring $local_file to ROSBot..."
    scp "$local_file" rosbot-ai:"$remote_path"
}

# Function: Check ROSBot connectivity
rosbot_ping() {
    if ssh rosbot-ai "echo 'Connection successful'" >/dev/null 2>&1; then
        echo "✅ ROSBot connection OK"
        return 0
    else
        echo "❌ Cannot connect to ROSBot"
        return 1
    fi
}

export -f rosbot_diagnostic rosbot_container_status rosbot_container_logs
export -f rosbot_ros_command rosbot_transfer_file rosbot_ping
EOF

# Make functions available
source ~/ai-agent-helpers.sh
```

---

### Strategy 3: AI Agent Command Templates
**Pre-structured commands for common AI agent tasks**

#### Step 3.1: Create Command Template Library
```bash
# Create template directory
mkdir -p ~/ai-agent-templates

# Phase 1 Diagnostic Template
cat > ~/ai-agent-templates/phase1-commands.sh << 'EOF'
#!/bin/bash
# AI Agent Phase 1 Command Templates
# Use these commands for systematic ROSBot diagnosis

# Template 1: Basic system check
ai_system_check() {
    echo "=== AI Agent System Check ==="
    rosbot_ping || return 1
    
    echo "Running comprehensive diagnostic..."
    rosbot_diagnostic
    
    # Parse results
    if [ -f /tmp/rosbot_diagnostic.json ]; then
        echo "📊 Diagnostic Summary:"
        python3 -c "
import json
with open('/tmp/rosbot_diagnostic.json') as f:
    data = json.load(f)
    
print(f\"Storage: {data['system']['storage_usage']}\")
print(f\"Memory: {data['system']['memory_usage']}\") 
print(f\"Running containers: {len(data['containers']['running'])}\")
print(f\"YOLO image exists: {data['containers']['yolo_image_exists']}\")
print(f\"Camera topics: {len(data['ros_topics']['camera_topics'])}\")
print(f\"YOLO topics: {len(data['ros_topics']['yolo_topics'])}\")
"
    fi
}

# Template 2: Container analysis
ai_container_analysis() {
    echo "=== AI Agent Container Analysis ==="
    
    containers=("microros" "rosbot" "astra" "rplidar" "yolo_ros")
    for container in "${containers[@]}"; do
        echo "--- $container ---"
        status=$(rosbot_container_status $container)
        if [ -n "$status" ]; then
            echo "Status: $status"
        else
            echo "Status: NOT RUNNING ❌"
        fi
    done
}

# Template 3: YOLO-specific diagnosis  
ai_yolo_diagnosis() {
    echo "=== AI Agent YOLO Diagnosis ==="
    
    # Check if yolo image exists
    echo "1. Checking YOLO image availability..."
    ssh rosbot-ai "docker images yolo_ros_cpu:local --format 'table {{.Repository}}\t{{.Tag}}\t{{.Size}}'"
    
    # Check yolo container status
    echo "2. Checking YOLO container status..."
    yolo_status=$(rosbot_container_status yolo_ros)
    echo "YOLO Status: ${yolo_status:-NOT RUNNING}"
    
    # If running, check topics
    if [ -n "$yolo_status" ]; then
        echo "3. Checking YOLO topics..."
        rosbot_ros_command yolo_ros "source /ws/install/setup.bash && ros2 topic list | grep yolo"
    else
        echo "3. YOLO container not running - cannot check topics"
    fi
    
    # Check logs if container exists
    echo "4. Checking recent YOLO logs..."
    rosbot_container_logs yolo_ros 10
}

# Template 4: Issue identification
ai_identify_issues() {
    echo "=== AI Agent Issue Identification ==="
    
    # Load diagnostic data
    if [ ! -f /tmp/rosbot_diagnostic.json ]; then
        echo "Running diagnostic first..."
        rosbot_diagnostic
    fi
    
    python3 -c "
import json
import sys

try:
    with open('/tmp/rosbot_diagnostic.json') as f:
        data = json.load(f)
    
    issues = []
    
    # Check storage
    storage = data['system']['storage_usage'].rstrip('%')
    if float(storage) > 85:
        issues.append(f'HIGH STORAGE USAGE: {storage}%')
    
    # Check memory  
    memory = data['system']['memory_usage'].rstrip('%')
    if float(memory) > 80:
        issues.append(f'HIGH MEMORY USAGE: {memory}%')
        
    # Check containers
    running_containers = len(data['containers']['running'])
    if running_containers < 4:
        issues.append(f'MISSING CONTAINERS: Only {running_containers}/5 running')
        
    # Check YOLO image
    if not data['containers']['yolo_image_exists']:
        issues.append('MISSING YOLO IMAGE: yolo_ros_cpu:local not found')
        
    # Check topics
    if len(data['ros_topics']['yolo_topics']) == 0:
        issues.append('NO YOLO TOPICS: YOLO node not publishing')
        
    if len(data['ros_topics']['camera_topics']) == 0:
        issues.append('NO CAMERA TOPICS: Camera not publishing')
    
    # Report issues
    if issues:
        print('🚨 IDENTIFIED ISSUES:')
        for i, issue in enumerate(issues, 1):
            print(f'{i}. {issue}')
        print(f'\\n📋 Recommended next action: Phase 2A (Image Deployment)' if 'MISSING YOLO IMAGE' in str(issues) else '\\n📋 Recommended next action: Phase 2B (Container Debugging)')
    else:
        print('✅ No critical issues identified')
        print('📋 Recommended next action: Phase 3 (Integration Testing)')
        
except Exception as e:
    print(f'❌ Error analyzing diagnostic data: {e}')
    sys.exit(1)
"
}

export -f ai_system_check ai_container_analysis ai_yolo_diagnosis ai_identify_issues
EOF
```

---

### Strategy 4: Alternative Access Methods (Fallbacks)

#### Option 4A: Web-based Robot Dashboard
```bash
# If SSH is problematic, create simple web interface on ROSBot
ssh rosbot-ai "cat > ~/web_dashboard.py" << 'EOF'
#!/usr/bin/env python3
import json, subprocess, http.server, socketserver
from datetime import datetime

class RobotDashboardHandler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path == '/api/status':
            self.send_response(200)
            self.send_header('Content-type', 'application/json')
            self.send_header('Access-Control-Allow-Origin', '*')
            self.end_headers()
            
            # Run diagnostic script and return results
            try:
                result = subprocess.run(['~/ai-agent-scripts/phase1-diagnostic.sh'], 
                                      capture_output=True, text=True, shell=True)
                self.wfile.write(result.stdout.encode())
            except Exception as e:
                self.wfile.write(json.dumps({"error": str(e)}).encode())
        else:
            super().do_GET()

# Start simple HTTP server on port 8080
with socketserver.TCPServer(("", 8080), RobotDashboardHandler) as httpd:
    print("ROSBot dashboard serving at port 8080")
    httpd.serve_forever()
EOF

# Start dashboard (run in background)
ssh rosbot-ai "nohup python3 ~/web_dashboard.py > /dev/null 2>&1 &"
```

#### Option 4B: File-based Communication
```bash
# If real-time access is problematic, use file-based status sharing
ssh rosbot-ai "cat > ~/status_updater.sh" << 'EOF'
#!/bin/bash
# Periodic status updates to shared location
while true; do
    ~/ai-agent-scripts/phase1-diagnostic.sh > /tmp/robot_status.json
    # Could sync to shared drive, web storage, etc.
    sleep 60
done
EOF

ssh rosbot-ai "nohup ~/status_updater.sh > /dev/null 2>&1 &"
```

---

## AI Agent Integration Workflow

### Step 1: Setup (One-time)
```bash
# Run setup once to establish AI agent access
source ~/ai-agent-helpers.sh
source ~/ai-agent-templates/phase1-commands.sh

# Verify connectivity
rosbot_ping
```

### Step 2: Execute Phase 1 (AI Agent)  
```bash
# AI agent can now run structured diagnostics
ai_system_check
ai_container_analysis  
ai_yolo_diagnosis
ai_identify_issues
```

### Step 3: Decision Making (AI Agent)
```bash
# AI agent analyzes results and routes to next phase
if grep -q "MISSING YOLO IMAGE" /tmp/rosbot_diagnostic.json; then
    echo "🎯 AI Decision: Execute Phase 2A - Image Deployment"
elif grep -q "YOLO" /tmp/rosbot_diagnostic.json; then
    echo "🎯 AI Decision: Execute Phase 2B - Container Debugging"  
else
    echo "🎯 AI Decision: Execute Phase 3 - Integration Testing"
fi
```

### Step 4: Automated Reporting
```bash
# Generate report for human review
cat > /tmp/ai_agent_report.md << EOF
# AI Agent Diagnostic Report - $(date)

## System Status
$(cat /tmp/rosbot_diagnostic.json | python3 -c "
import json, sys
data = json.load(sys.stdin)
print(f\"- Storage: {data['system']['storage_usage']}\")
print(f\"- Memory: {data['system']['memory_usage']}\")
print(f\"- Containers: {len(data['containers']['running'])}/5 running\")
print(f\"- YOLO Image: {'✅ Present' if data['containers']['yolo_image_exists'] else '❌ Missing'}\")
")

## Recommended Action
$(ai_identify_issues | tail -1)

## Next Steps
Execute the recommended phase based on identified issues.
EOF

echo "📄 AI Agent report saved to /tmp/ai_agent_report.md"
```

This setup enables AI agents to:
1. **Securely access** ROSBot via SSH keys
2. **Execute structured diagnostics** with JSON output  
3. **Make automated decisions** based on system state
4. **Route to appropriate phases** without human intervention
5. **Generate reports** for human oversight

The AI agent can now autonomously execute Phase 1 and determine the correct path forward for Phase 2+.
