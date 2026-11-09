# metallb

Installs the MetalLB Operator. After the CSV reports `Succeeded`, create the instance:

```bash
oc apply -f - <<'YAML'
apiVersion: metallb.io/v1beta1
kind: MetalLB
metadata:
  name: metallb
  namespace: metallb-system
YAML
```
