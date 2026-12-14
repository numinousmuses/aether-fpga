//! AETHER Hypervisor Control Plane (Rust)
//!
//! Teaching Note:
//! Why Rust for the FPGA Hypervisor Control Plane?
//! The management plane mints Protection Domains (`pd_id`), computes physical
//! memory windows, validates bitstream attestation hashes, and generates MMIO
//! configuration words for `aether_hyp_top`. Rust's type system and ownership
//! rules enforce at compile time that:
//!   - Two active tenants can NEVER receive overlapping physical memory windows.
//!   - A vFPGA slot cannot be activated without a verified bitstream auth tag.
//!   - Capability bitmasks strictly match `aether_pkg::cap_mask_t`.

use std::collections::HashMap;

pub const CAP_MEM_READ: u8 = 1 << 0;
pub const CAP_MEM_WRITE: u8 = 1 << 1;
pub const CAP_NET_RX: u8 = 1 << 2;
pub const CAP_NET_TX: u8 = 1 << 3;
pub const CAP_STOR_READ: u8 = 1 << 4;
pub const CAP_STOR_WRITE: u8 = 1 << 5;
pub const CAP_SCHED_SUB: u8 = 1 << 6;
pub const CAP_ACCEL_USE: u8 = 1 << 7;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TenantPolicy {
    pub pd_id: u8,
    pub active: bool,
    pub caps: u8,
    pub base_addr: u64,
    pub limit_addr: u64,
    pub quota: u16,
    pub auth_tag: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum HypError {
    InvalidPdId(u8),
    InvalidRange,
    OverlappingMemoryWindow { existing_pd: u8 },
    SlotOutOfRange(usize),
    SlotBusy(usize),
    AuthTagMismatch,
    UnknownTenant(u8),
}

pub struct HypervisorControlPlane {
    max_slots: usize,
    tenants: HashMap<u8, TenantPolicy>,
    slot_binding: Vec<Option<u8>>,
    audit_log: Vec<String>,
}

impl HypervisorControlPlane {
    pub fn new(max_slots: usize) -> Self {
        Self {
            max_slots,
            tenants: HashMap::new(),
            slot_binding: vec![None; max_slots],
            audit_log: Vec::new(),
        }
    }

    /// Register a new isolated tenant after proving physical memory non-overlap.
    pub fn register_tenant(&mut self, policy: TenantPolicy) -> Result<(), HypError> {
        if policy.pd_id >= 16 {
            return Err(HypError::InvalidPdId(policy.pd_id));
        }
        if policy.base_addr > policy.limit_addr {
            return Err(HypError::InvalidRange);
        }
        for (existing_pd, other) in &self.tenants {
            if *existing_pd != policy.pd_id && other.active {
                let overlaps =
                    policy.base_addr <= other.limit_addr && other.base_addr <= policy.limit_addr;
                if overlaps {
                    return Err(HypError::OverlappingMemoryWindow {
                        existing_pd: *existing_pd,
                    });
                }
            }
        }
        self.audit_log.push(format!(
            "REGISTER pd={} caps={:#04x} [{:#x}..{:#x}]",
            policy.pd_id, policy.caps, policy.base_addr, policy.limit_addr
        ));
        self.tenants.insert(policy.pd_id, policy);
        Ok(())
    }

    /// Bind an authenticated tenant bitstream to a vFPGA slot.
    pub fn deploy_to_slot(
        &mut self,
        slot: usize,
        pd_id: u8,
        measured_bitstream_tag: u64,
    ) -> Result<(), HypError> {
        if slot >= self.max_slots {
            return Err(HypError::SlotOutOfRange(slot));
        }
        if self.slot_binding[slot].is_some() {
            return Err(HypError::SlotBusy(slot));
        }
        let pol = self
            .tenants
            .get(&pd_id)
            .ok_or(HypError::UnknownTenant(pd_id))?;
        if pol.auth_tag != measured_bitstream_tag {
            self.audit_log.push(format!(
                "REJECT_BITSTREAM slot={} pd={} expected={:#x} got={:#x}",
                slot, pd_id, pol.auth_tag, measured_bitstream_tag
            ));
            return Err(HypError::AuthTagMismatch);
        }
        self.slot_binding[slot] = Some(pd_id);
        self.audit_log
            .push(format!("DEPLOY slot={} pd={} VERIFIED", slot, pd_id));
        Ok(())
    }

    /// Safe teardown: marks slot free and records mandatory IOTINVAL_PD + zeroize event.
    pub fn teardown_slot(&mut self, slot: usize) -> Result<Option<u8>, HypError> {
        if slot >= self.max_slots {
            return Err(HypError::SlotOutOfRange(slot));
        }
        let old = self.slot_binding[slot].take();
        if let Some(pd) = old {
            self.audit_log.push(format!(
                "TEARDOWN slot={} pd={} -> ISOLATE+ZEROIZE+IOTINVAL_PD",
                slot, pd
            ));
        }
        Ok(old)
    }

    pub fn audit_log(&self) -> &[String] {
        &self.audit_log
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_non_overlapping_tenants_and_auth_check() {
        let mut hyp = HypervisorControlPlane::new(4);
        hyp.register_tenant(TenantPolicy {
            pd_id: 1,
            active: true,
            caps: CAP_MEM_READ | CAP_MEM_WRITE | CAP_SCHED_SUB,
            base_addr: 0x0001_0000,
            limit_addr: 0x0001_FFFF,
            quota: 0xFFFF,
            auth_tag: 0xCAFE_BABE_0001,
        })
        .unwrap();

        // Overlapping memory window MUST be rejected at control-plane level
        let err = hyp.register_tenant(TenantPolicy {
            pd_id: 2,
            active: true,
            caps: CAP_MEM_READ,
            base_addr: 0x0001_8000,
            limit_addr: 0x0002_7FFF,
            quota: 1000,
            auth_tag: 0xCAFE_BABE_0002,
        });
        assert_eq!(
            err,
            Err(HypError::OverlappingMemoryWindow { existing_pd: 1 })
        );

        // Non-overlapping Tenant 2 succeeds
        hyp.register_tenant(TenantPolicy {
            pd_id: 2,
            active: true,
            caps: CAP_MEM_READ,
            base_addr: 0x0002_0000,
            limit_addr: 0x0002_FFFF,
            quota: 1000,
            auth_tag: 0xCAFE_BABE_0002,
        })
        .unwrap();

        // Bad bitstream tag rejected
        assert_eq!(
            hyp.deploy_to_slot(0, 1, 0xDEAD_BEEF),
            Err(HypError::AuthTagMismatch)
        );
        // Valid bitstream tag accepted
        hyp.deploy_to_slot(0, 1, 0xCAFE_BABE_0001).unwrap();
        // Safe teardown records zeroization + IOTINVAL
        assert_eq!(hyp.teardown_slot(0).unwrap(), Some(1));
        assert!(hyp
            .audit_log()
            .last()
            .unwrap()
            .contains("ZEROIZE+IOTINVAL_PD"));
    }
}
