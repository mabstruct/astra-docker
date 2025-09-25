# Quick AI Agent Setup Guide

## 🚀 Rapid AI Agent Deployment (5 minutes)

This guide enables AI coding agents to work autonomously on ROSBot diagnostics and fixes.

### Step 1: One-Time SSH Setup (2 minutes)
```bash
# Generate AI agent SSH key
ssh-keygen -t ed25519 -f ~/.ssh/rosbot_ai_agent -N "" -C "ai-agent@rosbot"

# Deploy to ROSBot (replace <robot-ip> with actual IP)
export ROBOT_IP=<robot-ip>
ssh-copy-id -i ~/.ssh/rosbot_ai_agent.pub rosbot@$ROBOT_IP

# Create SSH config
cat >> ~/.ssh/config << EOF
Host rosbot-ai
    HostName $ROBOT_IP
    User rosbot  
    IdentityFile ~/.ssh/rosbot_ai_agent
    IdentitiesOnly yes
    ConnectTimeout 10
EOF
```

### Step 2: Deploy AI Scripts to ROSBot (1 minute)
```bash
# Download and execute AI setup
curl -s https://raw.githubusercontent.com/your-repo/planning/ai-agent-setup.sh | bash

# OR manually deploy core script:
ssh rosbot-ai "mkdir -p ~/ai-scripts && cat > ~/ai-scripts/diagnostic.sh" << 'EOF'
#!/bin/bash
echo '{"containers":'$(docker ps --format '"{{.Names}}"' | jq -R . | jq -s .)','
echo '"yolo_image":'$(docker images yolo_ros_cpu:local -q | wc -l | grep -q 1 && echo true || echo false)','  
echo '"storage":"'$(df -h / | awk 'NR==2{print $5}')'",'
echo '"memory":"'$(free | awk 'NR==2{printf "%.0f%%", $3*100/($3+$4)}')'"}'
EOF

ssh rosbot-ai "chmod +x ~/ai-scripts/diagnostic.sh"
```

### Step 3: AI Agent Helper Functions (1 minute)
```bash
# Create local AI helper functions
cat > ~/rosbot-ai-helpers.sh << 'EOF'
#!/bin/bash

# Core AI agent functions
rosbot_status() {
    ssh rosbot-ai "~/ai-scripts/diagnostic.sh" 2>/dev/null | python3 -c "
import json, sys
try:
    data = json.load(sys.stdin)
    print(f\"Containers: {len(data['containers'])}/5\")
    print(f\"YOLO Image: {'✅' if data['yolo_image'] else '❌'}\") 
    print(f\"Storage: {data['storage']}\")
    print(f\"Memory: {data['memory']}\")
    
    # Decision logic
    if not data['yolo_image']:
        print('🎯 Next: Phase 2A - Deploy YOLO image')
    elif len(data['containers']) < 4:
        print('🎯 Next: Phase 2B - Debug containers')  
    else:
        print('🎯 Next: Phase 3 - Integration test')
except:
    print('❌ Connection failed')
"
}

rosbot_logs() { ssh rosbot-ai "docker logs ${1:-yolo_ros} --tail 20" 2>/dev/null; }
rosbot_exec() { ssh rosbot-ai "$1" 2>/dev/null; }
rosbot_deploy_image() {
    echo "🚀 Deploying YOLO image to ROSBot..."
    docker save yolo_ros_cpu:local | gzip | ssh rosbot-ai "gunzip | docker load"
}

export -f rosbot_status rosbot_logs rosbot_exec rosbot_deploy_image
EOF

source ~/rosbot-ai-helpers.sh
echo "✅ AI agent helpers loaded"
```

### Step 4: Test AI Agent Access (30 seconds)
```bash
# Test all AI agent functions
echo "🔍 Testing AI agent access..."
rosbot_status

# If successful, AI agent can now:
# - rosbot_status          # Get system status + next action
# - rosbot_logs yolo_ros   # Check container logs  
# - rosbot_exec "docker ps" # Run any command
# - rosbot_deploy_image    # Deploy new images
```

## 🤖 AI Agent Usage Patterns

### Pattern 1: Quick Health Check
```bash
# Single command system assessment
rosbot_status
# Output: Shows container count, image status, resources + recommended next phase
```

### Pattern 2: Issue Investigation  
```bash
# Deep dive into specific problems
rosbot_logs yolo_ros                    # Check YOLO container logs
rosbot_exec "docker images | grep yolo" # Check image availability  
rosbot_exec "docker stats --no-stream"  # Resource usage
```

### Pattern 3: Automated Fixes
```bash
# Deploy missing image
if rosbot_status | grep -q "Deploy YOLO image"; then
    rosbot_deploy_image
fi

# Restart failed containers
rosbot_exec "docker compose restart yolo_ros"
```

### Pattern 4: Continuous Monitoring
```bash
# Monitor system over time
while true; do
    echo "$(date): $(rosbot_status | head -1)"
    sleep 60
done
```

## 🎯 AI Agent Decision Tree

```mermaid
graph TD
    A[rosbot_status] --> B{YOLO Image?}
    B -->|Missing| C[Phase 2A: Deploy Image]
    B -->|Present| D{Containers Running?}
    D -->|<4| E[Phase 2B: Debug Containers]  
    D -->|4-5| F{Topics Available?}
    F -->|No| G[Phase 3: Integration Test]
    F -->|Yes| H[Phase 4: Performance Tune]
```

## 🔧 Troubleshooting AI Agent Issues

### SSH Connection Fails
```bash
# Test basic connectivity
ping $ROBOT_IP
ssh -v rosbot-ai echo "test"  # Verbose SSH debug
```

### Permission Denied
```bash
# Re-deploy SSH key
ssh-copy-id -f -i ~/.ssh/rosbot_ai_agent.pub rosbot@$ROBOT_IP
```

### Command Timeout
```bash  
# Add timeout to commands
timeout 30s rosbot_status
```

### JSON Parsing Errors
```bash
# Test raw output
ssh rosbot-ai "~/ai-scripts/diagnostic.sh"
# Should return valid JSON
```

## 🚀 Ready to Go!

After setup, AI agents can autonomously:
1. **Diagnose** ROSBot system state in seconds
2. **Identify** critical issues automatically  
3. **Route** to appropriate fix phases
4. **Execute** repairs and deployments
5. **Monitor** system health continuously

**Next Action**: Run `rosbot_status` to begin AI-guided troubleshooting!