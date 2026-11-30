# Dedicated SSH key pair for the lab (never your personal key). The private key
# stays in ansible/.secrets/ (gitignored); the public key is injected into the
# VMs by cloud-init. It has no passphrase so that Ansible can run unattended.
LAB_KEY := $(CURDIR)/ansible/.secrets/homelab_ed25519
ADMIN 	:= ubuntu

# -var has the highest precedence, so it also wins over terraform.tfvars.
TF      := terraform -chdir=terraform
TF_VARS := -var ssh_public_key_path=$(LAB_KEY).pub

# Extra arguments for ansible-playbook, e.g.:
#   make configure ANSIBLE_ARGS="--tags monitoring"
ANSIBLE_ARGS ?=
SSH_OPTS := -i $(LAB_KEY) -o IdentitiesOnly=yes \
            -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null

.PHONY: key init fmt validate plan infra configure up monitoring ping ssh destroy clean rebuild status start stop force-stop

# --- SSH key ---------------------------------------------------------------

$(LAB_KEY):
	mkdir -p $(dir $@)
	test -f $@ || ssh-keygen -q -t ed25519 -N "" -f $@ -C homelab
	@echo "Created homelab SSH key: $@"

## Create the dedicated lab SSH key if it does not exist
key: $(LAB_KEY)

# --- Terraform ---------------------------------------------------------------

## terraform init
init:
	@$(TF) init

## Format the Terraform code
fmt:
	@$(TF) fmt

## Validate the Terraform code
validate: init
	@$(TF) validate

## Show what Terraform would change
plan: key init
	@$(TF) plan $(TF_VARS)

## Create the network, VMs and certificates (terraform apply)
infra: key init
	@$(TF) apply -auto-approve $(TF_VARS)

# --- Ansible -----------------------------------------------------------------

## Configure the VMs: GitLab, k3s, runner, monitoring
configure: 
	cd ansible && ansible-galaxy collection install -r requirements.yml
	cd ansible && ansible-playbook site.yml $(ANSIBLE_ARGS)

## Re-run only the monitoring part of the playbook
monitoring: 
	$(MAKE) configure ANSIBLE_ARGS="--tags monitoring"

## Check that Ansible can reach every VM
ping: 
	@cd ansible && ansible all -m ping -i inventory.ini

# --- Everything --------------------------------------------------------------

## Build the whole lab: VMs first, then their configuration
up: infra configure

## Log in to a VM: make ssh HOST=192.168.100.10
ssh: 
	@test -n "$(HOST)" || { echo "usage: make ssh HOST=<ip>"; exit 1; }
	ssh $(SSH_OPTS) $(ADMIN)@$(HOST)

## Destroy the VMs, then remove the generated files
destroy: key 
	$(TF) destroy -auto-approve $(TF_VARS)
	@$(MAKE) clean

## Remove generated files: inventory, certificates, secrets, SSH key
clean: 
	rm -rf ansible/.secrets ansible/pki ansible/inventory.ini

# Sub-makes on purpose: `clean` deletes the SSH key, and a single make run would
# still think the key exists when `up` needs it again.
## Destroy everything and build it again
rebuild: 
	$(MAKE) destroy
	$(MAKE) up

status: ## Show the state and IP of every lab VM
	@bash bin/lab-vms status

start: ## Start every lab VM
	@bash bin/lab-vms start

stop: ## Gracefully shut down every lab VM
	@bash bin/lab-vms stop

force-stop: ## Power off every lab VM immediately (nothing is deleted)
	@bash bin/lab-vms force-stop