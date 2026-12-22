//
//  TransactionService+AddressLinking.swift
//  Arke
//
//  Transaction-address linking and internal transfer detection.
//  Marks addresses as used and identifies self-transfers.
//

import Foundation
import SwiftData
import ArkeUI
import os

// MARK: - TransactionService+AddressLinking

extension TransactionService {
    
    // MARK: Public Methods
    
    /// Link a transaction to its address for internal transfer detection.
    ///
    /// Leaves the category alone. It used to write "internal_transfer" there,
    /// which is no `MovementCategory`, so until the next upsert restored it a
    /// new refresh showed on Activity as a plain move with no fee.
    /// - Parameter transaction: The transaction to link
    func linkTransactionToAddress(_ transaction: PersistentTransaction) async {
        guard let addressService = addressService else {
            // AddressService not available yet - this is OK during initialization
            return
        }
        
        guard let address = transaction.address else {
            // No address on transaction - this is normal for some transaction types
            // However, we still need to check for category-based internal transfers below
            
            // Handle all transfer/internal operations by category (for transactions without addresses)
            let category = transaction.category ?? .unknown
            if category == .refresh || category == .boarding || category == .exit || category == .offboarding {
                await autoTagInternalTransfer(transaction)
                Self.logger.info("Auto-tagged internal operation: \(transaction.txid) (category: \(category.displayName))")
            }
            
            return
        }
        
        // Handle received transactions: mark address as used
        if transaction.type == "received" {
            let marked = await addressService.markAddressAsUsed(
                address: address,
                transaction: transaction
            )
            if !marked {
                unlinkedReceiveCount += 1
            }
            
            // Link the address to transaction
            if let persistentAddr = await addressService.getAddressByString(address) {
                transaction.receivingAddress = persistentAddr
                Self.logger.info("Linked received transaction \(transaction.txid) to address \(address)")
            }
        }
        
        // Handle sent transactions: check if internal transfer
        // This includes regular sends and onchain sends (bark.offboard send_onchain)
        if transaction.type == "sent" {
            let isOwn = await addressService.isOwnAddress(address)
            if isOwn {
                // This is an internal transfer! The receivingAddress link marks it
                let category = transaction.category ?? .unknown
                
                // Link to receiving address
                if let persistentAddr = await addressService.getAddressByString(address) {
                    transaction.receivingAddress = persistentAddr
                    if category == .onchainSend {
                        Self.logger.info("Detected onchain send to own address: \(transaction.txid) to \(address)")
                    } else {
                        Self.logger.info("Detected internal transfer: \(transaction.txid) to \(address)")
                    }
                }
                
                // Auto-tag with "Balance" system tag
                await autoTagInternalTransfer(transaction)
            }
        }
        
        // Handle all transfer/internal operations by category (for transactions with addresses)
        let category = transaction.category ?? .unknown
        if category == .refresh || category == .boarding || category == .exit || category == .offboarding {
            // Link to address if available
            if let persistentAddr = await addressService.getAddressByString(address) {
                transaction.receivingAddress = persistentAddr
            }

            await autoTagInternalTransfer(transaction)
            Self.logger.info("Auto-tagged internal operation: \(transaction.txid) (category: \(category.displayName))")
        }
    }
}
