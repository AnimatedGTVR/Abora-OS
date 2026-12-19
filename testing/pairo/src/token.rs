use std::fs::File;
use std::io::{self, Read};

pub fn code() -> io::Result<String> {
    let mut rng = File::open("/dev/urandom")?;
    loop {
        let mut bytes = [0; 4];
        rng.read_exact(&mut bytes)?;
        let n = u32::from_ne_bytes(bytes);
        if n < 4_294_000_000 {
            let n = n % 1_000_000;
            return Ok(format!("{:03}-{:03}", n / 1000, n % 1000));
        }
    }
}

pub fn token() -> io::Result<String> {
    let mut bytes = [0; 32];
    File::open("/dev/urandom")?.read_exact(&mut bytes)?;
    Ok(bytes.iter().map(|b| format!("{b:02x}")).collect())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn code_format() {
        let c = code().unwrap();
        assert_eq!(c.len(), 7);
        assert_eq!(c.as_bytes()[3], b'-');
        assert!(c.bytes().enumerate().all(|(i,b)| i == 3 || b.is_ascii_digit()));
    }
    #[test]
    fn token_format() {
        let t = token().unwrap();
        assert_eq!(t.len(), 64);
        assert!(t.bytes().all(|b| b.is_ascii_hexdigit()));
    }
}
