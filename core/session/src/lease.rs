use std::net::Ipv4Addr;

use crate::SessionError;

/// An exclusive IPv4 address assigned to one logical tunnel.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AddressLease {
    pub address: Ipv4Addr,
    pub prefix_len: u8,
}

/// Gateway address allocator for one private client network.
///
/// Offset 0 is the network address and offset 1 is reserved for the in-tunnel
/// resolver, so client leases start at offset 2. Released addresses are reused
/// before new offsets are handed out.
#[derive(Debug)]
pub struct LeasePool {
    network: u32,
    prefix_len: u8,
    capacity: u32,
    next_offset: u32,
    reclaimed: Vec<u32>,
}

impl LeasePool {
    pub fn new(network: Ipv4Addr, prefix_len: u8) -> Result<Self, SessionError> {
        if !(8..=30).contains(&prefix_len) {
            return Err(SessionError::InvalidLeasePool);
        }
        let base = u32::from(network);
        let mask = if prefix_len == 32 {
            u32::MAX
        } else {
            u32::MAX << (32 - prefix_len)
        };
        let network = base & mask;
        // Usable host offsets: 2 ..= (block size - 2), excluding network and
        // broadcast. Offset 1 is the gateway resolver.
        let block = 1u32 << (32 - prefix_len);
        let capacity = block.saturating_sub(3);
        if capacity == 0 {
            return Err(SessionError::InvalidLeasePool);
        }
        Ok(Self {
            network,
            prefix_len,
            capacity,
            next_offset: 2,
            reclaimed: Vec::new(),
        })
    }

    pub fn capacity(&self) -> u32 {
        self.capacity
    }

    pub fn prefix_len(&self) -> u8 {
        self.prefix_len
    }

    /// The gateway's own address inside the tunnel.
    pub fn gateway_address(&self) -> Ipv4Addr {
        Ipv4Addr::from(self.network.wrapping_add(1))
    }

    pub fn allocate(&mut self) -> Result<AddressLease, SessionError> {
        let offset = match self.reclaimed.pop() {
            Some(offset) => offset,
            None => {
                if self.next_offset - 2 >= self.capacity {
                    return Err(SessionError::LeaseExhausted);
                }
                let offset = self.next_offset;
                self.next_offset += 1;
                offset
            }
        };
        Ok(AddressLease {
            address: Ipv4Addr::from(self.network.wrapping_add(offset)),
            prefix_len: self.prefix_len,
        })
    }

    pub fn release(&mut self, lease: AddressLease) {
        let offset = u32::from(lease.address).wrapping_sub(self.network);
        if (2..self.next_offset).contains(&offset) && !self.reclaimed.contains(&offset) {
            self.reclaimed.push(offset);
        }
    }

    pub fn allocated(&self) -> u32 {
        (self.next_offset - 2) - self.reclaimed.len() as u32
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn allocates_sequential_exclusive_addresses() {
        let mut pool = LeasePool::new("10.66.0.0".parse().unwrap(), 16).unwrap();
        let first = pool.allocate().unwrap();
        let second = pool.allocate().unwrap();
        assert_eq!(first.address, Ipv4Addr::new(10, 66, 0, 2));
        assert_eq!(second.address, Ipv4Addr::new(10, 66, 0, 3));
        assert_eq!(pool.gateway_address(), Ipv4Addr::new(10, 66, 0, 1));
        assert_eq!(pool.allocated(), 2);
    }

    #[test]
    fn released_addresses_are_reused() {
        let mut pool = LeasePool::new("10.66.0.0".parse().unwrap(), 24).unwrap();
        let first = pool.allocate().unwrap();
        let second = pool.allocate().unwrap();
        pool.release(first);
        let reused = pool.allocate().unwrap();
        assert_eq!(reused, first);
        assert_ne!(reused, second);
    }

    #[test]
    fn exhaustion_is_reported_and_never_wraps() {
        // /30: network .0, resolver .1, one client address .2, broadcast .3.
        let mut pool = LeasePool::new("10.9.0.0".parse().unwrap(), 30).unwrap();
        assert_eq!(pool.capacity(), 1);
        let lease = pool.allocate().unwrap();
        assert_eq!(lease.address, Ipv4Addr::new(10, 9, 0, 2));
        assert_eq!(pool.allocate(), Err(SessionError::LeaseExhausted));
        pool.release(lease);
        assert_eq!(pool.allocate().unwrap(), lease);
    }

    #[test]
    fn rejects_unusable_pools() {
        assert!(LeasePool::new("10.0.0.0".parse().unwrap(), 31).is_err());
        assert!(LeasePool::new("10.0.0.0".parse().unwrap(), 0).is_err());
        assert!(LeasePool::new("10.0.0.0".parse().unwrap(), 4).is_err());
    }
}
